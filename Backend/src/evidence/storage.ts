import { createHash, randomUUID } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { GetObjectCommand, PutObjectCommand, DeleteObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { ApiError } from '../common/errors.js';

export const MAX_TEAM_DOCUMENT_BYTES = 50 * 1024 * 1024; // 50 MB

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
    const hash = createHash('sha256');
    let byteLength = 0;
    let detected: ReturnType<typeof detectDocumentMagic> = null;
    let headBuf = Buffer.alloc(0);

    const validator = new Transform({
      transform(chunk: Buffer, _enc, cb) {
        byteLength += chunk.length;
        if (byteLength > maxBytes) {
          cb(new ApiError(413, 'DOCUMENT_TOO_LARGE', 'Tệp minh chứng vượt quá giới hạn 50 MB.'));
          return;
        }
        if (!detected) {
          headBuf = Buffer.concat([headBuf, chunk]);
          if (headBuf.length >= 8) {
            detected = detectDocumentMagic(headBuf);
            if (!detected) {
              cb(new ApiError(422, 'UNSUPPORTED_DOCUMENT_FORMAT', 'Chỉ chấp nhận tệp PDF, JPEG hoặc PNG hợp lệ.'));
              return;
            }
          }
        }
        hash.update(chunk);
        cb(null, chunk);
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

    try {
      await pipeline(stream, validator, createWriteStream(temporary, { flags: 'wx', mode: 0o600 }));
      const key = validDocumentKey(`docs/${id}.${detected!.ext}`);
      const target = resolve(this.root, key);
      await mkdir(dirname(target), { recursive: true });
      await rename(temporary, target);
      return {
        mimeType: detected!.mimeType,
        ext: detected!.ext,
        sha256: hash.digest('hex'),
        byteLength,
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
    const chunks: Buffer[] = [];
    let total = 0;
    for await (const chunk of stream) {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      total += buf.length;
      if (total > maxBytes) throw new ApiError(413, 'DOCUMENT_TOO_LARGE', 'Tệp minh chứng vượt quá giới hạn 50 MB.');
      chunks.push(buf);
    }
    if (total === 0) throw new ApiError(422, 'INVALID_DOCUMENT', 'Tệp tải lên đang trống.');
    const body = Buffer.concat(chunks);
    const detected = detectDocumentMagic(body);
    if (!detected) throw new ApiError(422, 'UNSUPPORTED_DOCUMENT_FORMAT', 'Chỉ chấp nhận tệp PDF, JPEG hoặc PNG hợp lệ.');
    const key = validDocumentKey(`docs/${id}.${detected.ext}`);
    await this.client.send(new PutObjectCommand({
      Bucket: this.bucket,
      Key: key,
      Body: body,
      ContentType: detected.mimeType,
      ServerSideEncryption: 'AES256',
      ChecksumSHA256: createHash('sha256').update(body).digest('base64'),
    }));
    return {
      mimeType: detected.mimeType,
      ext: detected.ext,
      sha256: createHash('sha256').update(body).digest('hex'),
      byteLength: total,
      storageKey: key,
    };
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
