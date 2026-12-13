import { createHash, randomUUID } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { GetObjectCommand, PutObjectCommand, DeleteObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { AppConfig } from '../common/config.js';
import { ApiError } from '../common/errors.js';

export const MAX_TEAM_DOCUMENT_BYTES = 15 * 1024 * 1024; // 15 MB

export interface DocumentUploadResult {
  mimeType: 'application/pdf' | 'image/jpeg' | 'image/png';
  ext: 'pdf' | 'jpg' | 'png';
  sha256: string;
  byteLength: number;
  storageKey: string;
}

export interface ObjectStorage {
  put(key: string, bytes: Buffer): Promise<void>;
  get(key: string): Promise<Buffer>;
  delete(key: string): Promise<void>;
  putDocumentStream?(id: string, stream: Readable, maxBytes?: number): Promise<DocumentUploadResult>;
  getDocumentBytes?(key: string): Promise<Buffer>;
  deleteDocument?(key: string): Promise<void>;
}

function validKey(key: string) {
  if (!/^[a-f0-9-]{36}(?:\.thumb)?\.jpg$/.test(key)) throw new Error('Invalid internal media key');
  return key;
}

export function validDocumentKey(key: string) {
  if (!/^docs\/[a-f0-9-]{36}\.(pdf|jpg|png)$/.test(key)) throw new Error('Invalid internal document key');
  return key;
}

export function detectDocumentMagic(head: Buffer): { mimeType: 'application/pdf' | 'image/jpeg' | 'image/png'; ext: 'pdf' | 'jpg' | 'png' } | null {
  if (head.length >= 5 && head.subarray(0, 5).toString('ascii') === '%PDF-') {
    return { mimeType: 'application/pdf', ext: 'pdf' };
  }
  if (head.length >= 3 && head[0] === 0xff && head[1] === 0xd8 && head[2] === 0xff) {
    return { mimeType: 'image/jpeg', ext: 'jpg' };
  }
  if (
    head.length >= 8 &&
    head[0] === 0x89 &&
    head[1] === 0x50 &&
    head[2] === 0x4e &&
    head[3] === 0x47 &&
    head[4] === 0x0d &&
    head[5] === 0x0a &&
    head[6] === 0x1a &&
    head[7] === 0x0a
  ) {
    return { mimeType: 'image/png', ext: 'png' };
  }
  return null;
}

async function spoolDocumentToFile(
  stream: Readable,
  destinationPath: string,
  maxBytes: number,
): Promise<{
  mimeType: 'application/pdf' | 'image/jpeg' | 'image/png';
  ext: 'pdf' | 'jpg' | 'png';
  sha256Hex: string;
  sha256Base64: string;
  byteLength: number;
}> {
  const hash = createHash('sha256');
  let byteLength = 0;
  let detected: ReturnType<typeof detectDocumentMagic> = null;
  let headBuf = Buffer.alloc(0);
  const limitMb = Math.max(1, Math.round(maxBytes / (1024 * 1024)));

  const validator = new Transform({
    transform(chunk: Buffer, _enc, cb) {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      byteLength += buf.length;
      if (byteLength > maxBytes) {
        cb(new ApiError(413, 'DOCUMENT_TOO_LARGE', `Tệp minh chứng vượt quá giới hạn ${limitMb} MB.`));
        return;
      }
      if (!detected) {
        headBuf = Buffer.concat([headBuf, buf]);
        if (headBuf.length >= 8) {
          detected = detectDocumentMagic(headBuf);
          if (!detected) {
            cb(new ApiError(422, 'UNSUPPORTED_DOCUMENT_FORMAT', 'Chỉ chấp nhận tệp PDF, JPEG hoặc PNG hợp lệ.'));
            return;
          }
          headBuf = Buffer.alloc(0);
        }
      }
      hash.update(buf);
      cb(null, buf);
    },
    flush(cb) {
      if (byteLength === 0) {
        cb(new ApiError(422, 'INVALID_DOCUMENT', 'Tệp tải lên đang trống.'));
        return;
      }
      if (!detected) {
        detected = detectDocumentMagic(headBuf);
      }
      if (!detected) {
        cb(new ApiError(422, 'UNSUPPORTED_DOCUMENT_FORMAT', 'Chỉ chấp nhận tệp PDF, JPEG hoặc PNG hợp lệ.'));
        return;
      }
      cb();
    },
  });

  await pipeline(stream, validator, createWriteStream(destinationPath, { flags: 'wx', mode: 0o600 }));
  const digest = hash.digest();
  return {
    mimeType: detected!.mimeType,
    ext: detected!.ext,
    sha256Hex: digest.toString('hex'),
    sha256Base64: digest.toString('base64'),
    byteLength,
  };
}

export class LocalObjectStorage implements ObjectStorage {
  constructor(private readonly root: string) {}
  async put(key: string, bytes: Buffer) {
    await mkdir(this.root, { recursive: true });
    const target = resolve(this.root, validKey(key));
    const temporary = resolve(this.root, randomUUID() + '.upload');
    try {
      await writeFile(temporary, bytes, { flag: 'wx', mode: 0o600 });
      await rename(temporary, target);
    } catch (error) { await unlink(temporary).catch(() => undefined); throw error; }
  }
  get(key: string) { return readFile(resolve(this.root, validKey(key))); }
  async delete(key: string): Promise<void> {
    const target = resolve(this.root, validKey(key));
    await unlink(target).catch(() => undefined);
  }
  async putDocumentStream(id: string, stream: Readable, maxBytes = MAX_TEAM_DOCUMENT_BYTES): Promise<DocumentUploadResult> {
    const docsDir = resolve(this.root, 'docs');
    await mkdir(docsDir, { recursive: true });
    const temporary = resolve(docsDir, `${randomUUID()}.upload`);
    try {
      const spooled = await spoolDocumentToFile(stream, temporary, maxBytes);
      const key = validDocumentKey(`docs/${id}.${spooled.ext}`);
      const target = resolve(this.root, key);
      await mkdir(dirname(target), { recursive: true });
      await rename(temporary, target);
      return {
        mimeType: spooled.mimeType,
        ext: spooled.ext,
        sha256: spooled.sha256Hex,
        byteLength: spooled.byteLength,
        storageKey: key,
      };
    } catch (error) {
      await unlink(temporary).catch(() => undefined);
      throw error;
    }
  }
  getDocumentBytes(key: string) {
    return readFile(resolve(this.root, validDocumentKey(key)));
  }
  getDocumentReadStream(key: string) {
    return createReadStream(resolve(this.root, validDocumentKey(key)));
  }
  async deleteDocument(key: string): Promise<void> {
    await unlink(resolve(this.root, validDocumentKey(key))).catch(() => undefined);
  }
}

export class S3ObjectStorage implements ObjectStorage {
  constructor(private readonly client: S3Client, private readonly bucket: string) {}
  async put(key: string, bytes: Buffer) {
    await this.client.send(new PutObjectCommand({ Bucket: this.bucket, Key: validKey(key), Body: bytes,
      ContentType: 'image/jpeg', ServerSideEncryption: 'AES256',
      ChecksumSHA256: createHash('sha256').update(bytes).digest('base64') }));
  }
  async get(key: string) {
    const object = await this.client.send(new GetObjectCommand({ Bucket: this.bucket, Key: validKey(key) }));
    if (!object.Body) throw new Error('Missing media body');
    return Buffer.from(await object.Body.transformToByteArray());
  }
  async delete(key: string): Promise<void> {
    await this.client.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: validKey(key) })).catch(() => undefined);
  }
  async putDocumentStream(id: string, stream: Readable, maxBytes = MAX_TEAM_DOCUMENT_BYTES): Promise<DocumentUploadResult> {
    const temporary = join(tmpdir(), `dacn-s3-doc-${randomUUID()}.upload`);
    try {
      const spooled = await spoolDocumentToFile(stream, temporary, maxBytes);
      const key = validDocumentKey(`docs/${id}.${spooled.ext}`);
      const readStream = createReadStream(temporary);
      try {
        await this.client.send(new PutObjectCommand({
          Bucket: this.bucket,
          Key: key,
          Body: readStream,
          ContentLength: spooled.byteLength,
          ContentType: spooled.mimeType,
          ServerSideEncryption: 'AES256',
          ChecksumSHA256: spooled.sha256Base64,
        }));
      } finally {
        readStream.destroy();
      }
      return {
        mimeType: spooled.mimeType,
        ext: spooled.ext,
        sha256: spooled.sha256Hex,
        byteLength: spooled.byteLength,
        storageKey: key,
      };
    } finally {
      await unlink(temporary).catch(() => undefined);
    }
  }
  async getDocumentBytes(key: string) {
    const object = await this.client.send(new GetObjectCommand({ Bucket: this.bucket, Key: validDocumentKey(key) }));
    if (!object.Body) throw new Error('Missing document body');
    return Buffer.from(await object.Body.transformToByteArray());
  }
  async deleteDocument(key: string): Promise<void> {
    await this.client.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: validDocumentKey(key) })).catch(() => undefined);
  }
}

export function createDefaultStorage(config: AppConfig, env: NodeJS.ProcessEnv = process.env): ObjectStorage {
  if (env.STORAGE_BACKEND === 's3') {
    if (!env.S3_BUCKET || !env.AWS_REGION) throw new Error('S3_BUCKET and AWS_REGION are required');
    if (env.S3_ENDPOINT && !env.S3_ENDPOINT.startsWith('https://')) throw new Error('S3 endpoint requires HTTPS');
    return new S3ObjectStorage(
      new S3Client({
        region: env.AWS_REGION,
        endpoint: env.S3_ENDPOINT,
        forcePathStyle: Boolean(env.S3_ENDPOINT),
      }),
      env.S3_BUCKET,
    );
  }
  if (config.NODE_ENV === 'production' && env.MEDIA_PERSISTENT_VOLUME !== 'true') {
    throw new Error('Production local media requires an explicitly configured persistent volume, or STORAGE_BACKEND=s3');
  }
  return new LocalObjectStorage(config.mediaDirectory);
}
