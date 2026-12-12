import 'reflect-metadata';
import { Body, Controller, Delete, Get, Headers, Inject, Module, Param, Post, Put, Query, Req, Res } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { FastifyAdapter, NestFastifyApplication } from '@nestjs/platform-fastify';
import cors from '@fastify/cors';
import helmet from '@fastify/helmet';
import multipart from '@fastify/multipart';
import rateLimit from '@fastify/rate-limit';
import { S3Client } from '@aws-sdk/client-s3';
import { AuthService, requireAdmin, requireRole } from './auth/auth.service.js';
import { AutoVerifyPhoneVerifier, ConsoleOtpPhoneVerifier, DynamicSmsGatewayPhoneVerifier, PhoneVerifier } from './auth/phone-verifier.js';
import { AdminAnalyticsService } from './admin/admin-analytics.service.js';
import { CatalogsService } from './common/catalogs.js';
import { AppConfig } from './common/config.js';
import { Database } from './common/database.js';
import { ApiError, ApiErrorFilter } from './common/errors.js';
import { Operations } from './common/operations.js';
import { PushService } from './common/push.service.js';
import { BoundedRateMap } from './common/rate-limit-map.js';
import { EvidenceService } from './evidence/evidence.service.js';
import { LocalObjectStorage, MAX_TEAM_DOCUMENT_BYTES, ObjectStorage, S3ObjectStorage } from './evidence/storage.js';
import { RequestsService } from './requests/requests.service.js';
import { dispatchController } from './dispatch/dispatch.controller.js';
import { adminListOfflineConflicts, adminResolveOfflineConflict } from './dispatch/offline-conflicts.js';
import { expectedRevision } from './requests/schemas.js';
import { vietnamProvinces } from './common/vietnam-regions.js';
import { MapService } from './map/map.service.js';
import { AndroidSmsGatewayClient } from './sms/sms-gateway.client.js';
import { SmsService } from './sms/sms.service.js';
import { TeamsService } from './teams/teams.service.js';

const SERVICES = Symbol('services');
interface Services {
  auth: AuthService;
  requests: RequestsService;
  evidence: EvidenceService;
  teams: TeamsService;
  map: MapService;
  sms: SmsService;
  push: PushService;
  catalogs: CatalogsService;
  adminAnalytics: AdminAnalyticsService;
  db: Database;
}
@Controller('api/v1')
class ApiController {
  private activeUploads=0;
  constructor(@Inject(SERVICES) private readonly service: Services) {}
  @Post('auth/login') login(@Body() body: unknown, @Req() req: any) { return this.service.auth.login(body, req?.ip); }
  @Get('auth/me') me(@Headers('authorization') token?: string) { return this.service.auth.authenticate(token, { allowUnapprovedTeam: true }); }
  @Put('auth/me') async updateMe(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.updateProfile(actor, body);
  }
  @Post('auth/consent') async consent(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.recordConsent(actor, body);
  }
  @Delete('auth/consent') async withdrawConsent(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.withdrawConsent(actor);
  }
  @Get('auth/my-data') async myData(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.exportMyData(actor);
  }
  @Delete('auth/account') async deleteAccount(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.deleteAccount(actor, body);
  }
  @Delete('auth/session') async logout(@Headers('authorization') token: string) {
    await this.service.auth.authenticate(token, { allowUnapprovedTeam: true }); await this.service.auth.logout(token); return { signedOut: true };
  }
  @Post('auth/register') register(@Body() body: unknown, @Req() req: any) {
    return this.service.auth.register(body, req?.ip);
  }
  @Put('auth/password') async changePassword(
    @Headers('authorization') token: string,
    @Body() body: unknown,
    @Req() req: any
  ) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.changePassword(actor, token, body, req?.ip);
  }
  @Post('auth/verify') verifyOtp(@Body() body: unknown) {
    return this.service.auth.verifyOtp(body);
  }
  @Post('auth/otp/resend') resendOtp(@Body() body: unknown) {
    return this.service.auth.resendOtp(body);
  }
  @Post('auth/recovery') requestRecovery(@Body() body: unknown, @Req() req: any) {
    return this.service.auth.requestPasswordRecovery(body, req?.ip);
  }
  @Post('auth/recovery/confirm') confirmRecovery(@Body() body: unknown) {
    return this.service.auth.confirmPasswordRecovery(body);
  }
  @Get('admin/settings/otp-limits') async getOtpLimits(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token);
    requireAdmin(actor, 'settings:manage');
    return this.service.auth.getOtpLimits();
  }
  @Put('admin/settings/otp-limits') async updateOtpLimits(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.auth.updateOtpLimits(actor, body);
  }
  @Get('auth/notification-preferences') async getNotificationPreferences(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.getNotificationPreferences(actor);
  }
  @Put('auth/notification-preferences') async updateNotificationPreferences(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.auth.updateNotificationPreferences(actor, body);
  }
  @Post('auth/push-token') async registerPushToken(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.push.registerToken(actor, body);
  }
  @Delete('auth/push-token') async unregisterPushToken(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.push.unregisterToken(actor, body);
  }
  @Get('catalogs') async catalogs(@Headers('authorization') token: string) {
    await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    const dynamicCatalogs = await this.service.catalogs.getCatalogs();
    return { ...dynamicCatalogs, provinces: vietnamProvinces };
  }
  @Put('admin/catalogs') async updateCatalogs(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.catalogs.updateCatalogs(actor, body);
  }
  @Get('public/map/overview') publicMapOverview(@Query() query: unknown) {
    return this.service.map.publicOverview(query);
  }
  @Get('map/overview') async mapOverview(@Headers('authorization') token: string, @Query() query: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.map.overview(actor, query);
  }
  @Get('map/waiting-tasks') async mapWaitingTasks(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.map.waitingTasksOnMap(actor);
  }
  @Get('map/hazards') async listHazards(
    @Headers('authorization') token: string,
    @Query('includeInactive') includeInactive?: string,
    @Query('province') province?: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.map.listHazards(actor, includeInactive === '1', { province, before, limit });
  }
  @Post('map/hazards') async createHazard(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.map.createHazard(actor, body);
  }
  @Put('map/hazards/:id') async updateHazard(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.map.updateHazard(actor, id, body);
  }
  @Delete('map/hazards/:id') async deleteHazard(@Headers('authorization') token: string, @Param('id') id: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.map.deactivateHazard(actor, id);
  }
  @Get('map/packs') async mapPacks(@Headers('authorization') token: string) {
    await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.map.listOfflinePacks();
  }
  @Get('sms/config') async smsConfig(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.sms.getClientConfig(actor);
  }
  @Put('auth/sms-pin') async setSmsPin(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.setSmsPin(actor, body);
  }
  @Post('webhooks/sms/inbound') smsInbound(
    @Body() body: unknown,
    @Headers('x-sms-webhook-secret') secret?: string,
    @Headers('x-signature') signature?: string,
    @Headers('x-timestamp') timestamp?: string,
    @Req() req?: any
  ) {
    return this.service.sms.handleInboundWebhook(body, {
      secret,
      signature,
      timestamp,
      rawBody: req?.rawWebhookBody,
    });
  }
  @Get('admin/sms/settings') async getSmsSettings(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.adminGetSettings(actor);
  }
  @Put('admin/sms/settings') async updateSmsSettings(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.adminUpdateSettings(actor, body);
  }
  @Post('admin/sms/test') async testSmsGateway(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.sendTestSms(actor, body);
  }
  @Get('admin/sms/queue') async listSmsQueue(
    @Headers('authorization') token: string,
    @Query('status') status?: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.listQueue(actor, status, before, limit);
  }
  @Post('admin/sms/queue/:id/resolve') async resolveSmsQueue(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.sms.resolveQueueItem(actor, id, body);
  }
  @Post('teams/register') registerTeam(@Body() body: unknown) {
    return this.service.teams.registerTeam(body);
  }
  @Get('teams/me') async myTeam(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.teams.getMyTeam(actor);
  }
  @Put('teams/me') async updateMyTeam(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.teams.updateMyTeam(actor, body);
  }
  @Post('teams/me/documents') async uploadTeamDocument(@Headers('authorization') token: string, @Req() request: any) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    requireRole(actor, 'rescue');
    let title: string | undefined;
    let uploaded: Awaited<ReturnType<TeamsService['uploadDocument']>> | undefined;
    for await (const part of request.parts({ limits: { fileSize: MAX_TEAM_DOCUMENT_BYTES, files: 1, fields: 1, fieldSize: 4096, parts: 2 } })) {
      if (part.type === 'file') {
        if (uploaded || part.fieldname !== 'document') {
          part.file.resume();
          throw new ApiError(422, 'INVALID_UPLOAD', 'Chỉ nhận một tệp minh chứng cho mỗi lần tải.');
        }
        uploaded = await this.service.teams.uploadDocument(
          actor,
          title ?? part.filename ?? 'Tài liệu minh chứng',
          part.filename ?? 'document',
          part.file
        );
        if (part.file.truncated) {
          throw new ApiError(413, 'DOCUMENT_TOO_LARGE', 'Tệp minh chứng vượt quá giới hạn 50 MB.');
        }
      } else if (part.fieldname === 'title' && title === undefined) {
        title = String(part.value);
      } else {
        throw new ApiError(422, 'INVALID_UPLOAD', 'Trường tải tài liệu không được hỗ trợ.');
      }
    }
    if (!uploaded) throw new ApiError(422, 'INVALID_UPLOAD', 'Thiếu tệp minh chứng.');
    return uploaded;
  }
  @Delete('teams/me/documents/:id') async deleteTeamDocument(@Headers('authorization') token: string, @Param('id') id: string) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    return this.service.teams.deleteDocument(actor, id);
  }
  @Get('teams/documents/:id') async readTeamDocument(@Headers('authorization') token: string, @Param('id') id: string, @Res() response: any) {
    const actor = await this.service.auth.authenticate(token, { allowUnapprovedTeam: true });
    const doc = await this.service.teams.readDocument(actor, id);
    response.header('Cache-Control', 'private, no-store');
    const safeName = doc.originalName.replace(/["\r\n]/g, '_');
    return response.type(doc.mimeType).header('Content-Disposition', `inline; filename="${safeName}"`).send(doc.bytes);
  }
  @Get('admin/teams') async adminListTeams(
    @Headers('authorization') token: string,
    @Query('status') status?: string,
    @Query('province') province?: string,
    @Query('search') search?: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.listTeams(actor, status, { province, search, before, limit });
  }
  @Get('admin/teams/:id') async adminGetTeam(@Headers('authorization') token: string, @Param('id') id: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.getTeamDetail(actor, id);
  }
  @Post('admin/teams/:id/review') async adminReviewTeam(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.reviewTeam(actor, id, body);
  }
  @Get('admin/accounts') async adminListAccounts(
    @Headers('authorization') token: string,
    @Query('search') search?: string,
    @Query('role') role?: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.listAccounts(actor, search, role, before, limit);
  }
  @Post('admin/accounts') async adminProvisionAccount(@Headers('authorization') token: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.provisionAccount(actor, body);
  }
  @Post('admin/accounts/:id/lock') async adminLockAccount(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.setAccountLock(actor, id, true, body);
  }
  @Post('admin/accounts/:id/unlock') async adminUnlockAccount(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.setAccountLock(actor, id, false, body);
  }
  @Put('admin/accounts/:id/permissions') async adminUpdatePermissions(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.teams.updateAccountPermissions(actor, id, body);
  }
  @Get('admin/dashboard') async adminDashboard(@Headers('authorization') token: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.adminAnalytics.dashboard(actor);
  }
  @Get('admin/statistics') async adminStatistics(@Headers('authorization') token: string, @Query('days') days?: string) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.adminAnalytics.statistics(actor, { days });
  }
  @Get('admin/reports/export') async adminExportReport(
    @Headers('authorization') token: string,
    @Query('format') format: string | undefined,
    @Query('status') status: string | undefined,
    @Query('days') days: string | undefined,
    @Query('urgency') urgency: string | undefined,
    @Query('emergencyOnly') emergencyOnly: string | undefined,
    @Res() response: any,
  ) {
    const actor = await this.service.auth.authenticate(token);
    const result = await this.service.adminAnalytics.exportReport(actor, { format, status, days, urgency, emergencyOnly });
    response
      .header('Cache-Control', 'private, no-store')
      .header('Content-Disposition', `attachment; filename="${result.filename}"`);
    if (result.format === 'csv') {
      return response.type('text/csv; charset=utf-8').send(result.body);
    }
    return response.type('application/json; charset=utf-8').send(JSON.stringify(result.data, null, 2));
  }
  @Get('admin/audit') async adminAudit(
    @Headers('authorization') token: string,
    @Query('action') action?: string,
    @Query('limit') limit?: string,
    @Query('before') before?: string,
  ) {
    const actor = await this.service.auth.authenticate(token);
    return this.service.adminAnalytics.unifiedAudit(actor, { action, limit, before });
  }
  @Get('admin/offline-conflicts') async adminOfflineConflicts(
    @Headers('authorization') token: string,
    @Query('status') status?: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    const actor = await this.service.auth.authenticate(token);
    return adminListOfflineConflicts(this.service.db, actor, status, before, limit);
  }
  @Post('admin/offline-conflicts/:id/resolve') async adminResolveConflict(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    const actor = await this.service.auth.authenticate(token);
    return adminResolveOfflineConflict(this.service.db, actor, id, body);
  }
  @Get('requests') async list(@Headers('authorization') token: string, @Query('before') before?: string, @Query('limit') limit?: string) {
    return this.service.requests.list(await this.service.auth.authenticate(token), before, limit);
  }
  @Get('requests/:id') async get(@Headers('authorization') token: string, @Param('id') id: string, @Res({ passthrough: true }) response: any) {
    const item = await this.service.requests.get(await this.service.auth.authenticate(token), id);
    response.header('ETag', `"${item.revision}"`); return item;
  }
  @Post('requests') async create(@Headers('authorization') token: string, @Body() body: unknown) {
    return this.service.requests.create(await this.service.auth.authenticate(token), body);
  }
  @Put('requests/:id') async update(@Headers('authorization') token: string, @Param('id') id: string,
    @Headers('if-match') version: string, @Body() body: unknown) {
    return this.service.requests.update(await this.service.auth.authenticate(token), id, body, expectedRevision(version));
  }
  @Post('requests/:id/cancel') async cancel(@Headers('authorization') token: string, @Param('id') id: string,
    @Headers('if-match') version: string, @Body() body: unknown) {
    return this.service.requests.cancel(await this.service.auth.authenticate(token), id, body, expectedRevision(version));
  }
  @Put('requests/:id/evidence') async attachEvidence(@Headers('authorization') token:string,@Param('id') id:string,
    @Headers('if-match') version:string,@Body() body:unknown) {
    return this.service.requests.attachEvidence(await this.service.auth.authenticate(token),id,body,expectedRevision(version));
  }
  @Post('requests/:id/reviews') async review(@Headers('authorization') token: string, @Param('id') id: string,
    @Headers('if-match') version: string, @Body() body: unknown) {
    return this.service.requests.review(await this.service.auth.authenticate(token), id, body, expectedRevision(version));
  }
  @Post('requests/:id/reports') async report(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    return this.service.requests.report(await this.service.auth.authenticate(token), id, body);
  }
  @Post('requests/:id/feedback') async feedback(@Headers('authorization') token: string, @Param('id') id: string, @Body() body: unknown) {
    return this.service.requests.submitFeedback(await this.service.auth.authenticate(token), id, body);
  }
  @Get('requests/:id/similar') async similar(@Headers('authorization') token: string, @Param('id') id: string) {
    return this.service.requests.similar(await this.service.auth.authenticate(token), id);
  }
  @Get('requests/:id/history') async history(@Headers('authorization') token: string,@Param('id') id: string,@Query('before') before?: string,@Query('limit') limit?: string) {
    return this.service.requests.history(await this.service.auth.authenticate(token),id,before,limit);
  }
  @Get('requests/:id/reports') async requestReports(
    @Headers('authorization') token: string,
    @Param('id') id: string,
    @Query('before') before?: string,
    @Query('limit') limit?: string,
  ) {
    return this.service.requests.reports(await this.service.auth.authenticate(token), id, before, limit);
  }
  @Get('notices') async notices(
    @Headers('authorization') token: string,
    @Query('before') before?: string,
    @Query('all') all?: string,
    @Query('limit') limit?: string,
  ) {
    return this.service.requests.notices(await this.service.auth.authenticate(token, { allowUnapprovedTeam: true }), before, all === '1', limit);
  }
  @Put('notices/:id/read') async readNotice(@Headers('authorization') token: string, @Param('id') id: string) {
    return this.service.requests.readNotice(await this.service.auth.authenticate(token, { allowUnapprovedTeam: true }), id);
  }
  @Post('evidence') async upload(@Headers('authorization') token: string, @Req() request: any) {
    const actor = await this.service.auth.authenticate(token);
    if(this.activeUploads>=2)throw new ApiError(503,'IMAGE_PROCESSOR_BUSY','Hệ thống đang xử lý ảnh. Yêu cầu chính vẫn có thể gửi trước; ảnh sẽ được thử lại.');
    this.activeUploads++;
    try {
    let metadata: unknown;
    let bytes: Buffer | undefined;
    for await (const part of request.parts()) {
      if (part.type === 'file') {
        if (bytes || part.fieldname !== 'image') throw new ApiError(422, 'INVALID_UPLOAD', 'Chỉ nhận một ảnh cho mỗi thao tác tải.');
        bytes = await part.toBuffer();
        if (part.file.truncated) throw new ApiError(413, 'IMAGE_TOO_LARGE', 'Ảnh vượt giới hạn xử lý.');
      } else if (part.fieldname === 'metadata' && metadata === undefined) {
        try { metadata = JSON.parse(String(part.value)); }
        catch { throw new ApiError(422, 'INVALID_UPLOAD', 'Thông tin ảnh chưa hợp lệ.'); }
      } else { throw new ApiError(422, 'INVALID_UPLOAD', 'Trường tải ảnh không được hỗ trợ.'); }
    }
    if (!bytes || !metadata) throw new ApiError(422, 'INVALID_UPLOAD', 'Thiếu ảnh hoặc thông tin ảnh.');
    return await this.service.evidence.upload(actor, bytes, metadata);
    } finally {this.activeUploads--;}
  }
  @Get('evidence/:id') async image(@Headers('authorization') token: string, @Param('id') id: string,
    @Query('thumbnail') thumbnail: string, @Headers('if-none-match') etag: string, @Res() response: any) {
    const result = await this.service.evidence.read(await this.service.auth.authenticate(token), id, thumbnail === '1',etag);
    response.header('Cache-Control', 'private, no-cache').header('Vary','Authorization, Origin').header('ETag', result.etag);
    if (result.notModified) return response.status(304).send();
    return response.type('image/jpeg').header('Content-Disposition', `inline; filename="${id}.jpg"`).send(result.bytes);
  }
}

@Controller('health')
class HealthController {
  constructor(@Inject(SERVICES) private readonly service: Services) {}
  @Get('live') live() { return { status: 'ok' }; }
  @Get('ready') async ready() { await this.service.db.pool.query('SELECT 1'); return { status: 'ready' }; }
}

export async function createApp(config: AppConfig, db: Database, storage?: ObjectStorage, phoneVerifier?: PhoneVerifier) {
  const operations = new Operations(db);
  const push = new PushService(db, config);
  const catalogs = new CatalogsService(db);
  const gatewayClient = config.SMS_GATEWAY_API_URL && config.SMS_GATEWAY_USERNAME && config.SMS_GATEWAY_PASSWORD
    ? new AndroidSmsGatewayClient({
        apiUrl: config.SMS_GATEWAY_API_URL,
        username: config.SMS_GATEWAY_USERNAME,
        password: config.SMS_GATEWAY_PASSWORD,
        simNumber: config.SMS_GATEWAY_SIM_NUMBER,
      })
    : undefined;
  const sms = new SmsService(db, config, catalogs, gatewayClient, push);
  let verifier = phoneVerifier;
  if (!verifier) {
    if (config.NODE_ENV !== 'production' && config.DEMO_AUTO_VERIFY) {
      console.warn('DEMO_AUTO_VERIFY đang bật: số điện thoại KHÔNG được xác minh thật');
      verifier = new AutoVerifyPhoneVerifier(db);
    } else if (config.NODE_ENV !== 'production' && config.OTP_SENDER_MODE === 'console') {
      console.warn('OTP_SENDER_MODE=console đang bật: mã OTP được in ra console máy chủ (chỉ dùng phát triển)');
      verifier = new ConsoleOtpPhoneVerifier();
    } else {
      verifier = new DynamicSmsGatewayPhoneVerifier(() => sms.resolveOtpGatewayClient());
    }
  }
  const auth = new AuthService(db, config, verifier);
  const requests = new RequestsService(db, operations, config, catalogs, push);
  const adminAnalytics = new AdminAnalyticsService(db);
  if (!storage) {
    if (process.env.STORAGE_BACKEND === 's3') {
      if (!process.env.S3_BUCKET || !process.env.AWS_REGION) throw new Error('S3_BUCKET and AWS_REGION are required');
      if (process.env.S3_ENDPOINT && !process.env.S3_ENDPOINT.startsWith('https://')) throw new Error('S3 endpoint requires HTTPS');
      storage = new S3ObjectStorage(
        new S3Client({
          region: process.env.AWS_REGION,
          endpoint: process.env.S3_ENDPOINT,
          forcePathStyle: Boolean(process.env.S3_ENDPOINT),
        }),
        process.env.S3_BUCKET,
      );
    } else {
      if (config.NODE_ENV === 'production' && process.env.MEDIA_PERSISTENT_VOLUME !== 'true') {
        throw new Error('Production local media requires an explicitly configured persistent volume, or STORAGE_BACKEND=s3');
      }
      storage = new LocalObjectStorage(config.mediaDirectory);
    }
  }
  const services: Services = {
    auth,
    requests,
    evidence: new EvidenceService(db, operations, requests, storage, config),
    teams: new TeamsService(db, auth, storage, config),
    map: new MapService(db, config, push),
    sms,
    push,
    catalogs,
    adminAnalytics,
    db,
  };
  @Module({ controllers: [ApiController, HealthController, dispatchController(db, auth, operations, push)], providers: [{ provide: SERVICES, useValue: services }] })
  class AppModule {}
  const app = await NestFactory.create<NestFastifyApplication>(AppModule,
    new FastifyAdapter({
      bodyLimit: 256 * 1024,
      logger: {
        level: config.NODE_ENV === 'production' ? 'info' : 'debug',
        redact: ['req.headers.authorization', 'headers.authorization'],
        serializers: {
          req(req: any) {
            return {
              id: req.id,
              method: req.method,
              url: (req.url || '').split('?')[0],
            };
          },
        },
      },
      requestIdHeader: 'x-request-id',
      trustProxy: config.TRUST_PROXY,
      requestTimeout: 35_000,
      connectionTimeout: 10_000,
      keepAliveTimeout: 5000,
    }), { logger: ['error', 'warn'] });
  app.useGlobalFilters(new ApiErrorFilter());
  await app.register(helmet);
  await app.register(cors, { origin: (origin, done) => done(null, !origin || config.origins.includes(origin)), credentials: false });
  await app.register(multipart, { limits: { fileSize: config.MAX_IMAGE_BYTES, files: 1, fields: 1, fieldSize: 8192, parts: 2 } });
  await app.register(rateLimit, { max: 180, timeWindow: '1 minute',
    errorResponseBuilder: () => ({ code: 'RATE_LIMITED', message: 'Có quá nhiều thao tác. Vui lòng thử lại sau.' }) });
  const authRequests = new BoundedRateMap();
  const publicMapRequests = new BoundedRateMap();
  const authRateLimitedPaths = new Set([
    '/api/v1/auth/login',
    '/api/v1/auth/register',
    '/api/v1/teams/register',
    '/api/v1/auth/recovery',
    '/api/v1/auth/otp/resend',
    '/api/v1/auth/verify',
    '/api/v1/auth/recovery/confirm',
  ]);
  app.getHttpAdapter().getInstance().addHook('preParsing', async (request: any, _reply: any, payload: any) => {
    const pathname = (request.url || '').split('?')[0];
    if (pathname !== '/api/v1/webhooks/sms/inbound') return payload;
    const chunks: Buffer[] = [];
    for await (const chunk of payload) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    }
    const raw = Buffer.concat(chunks);
    request.rawWebhookBody = raw.toString('utf8');
    const { Readable } = await import('node:stream');
    return Readable.from(raw);
  });
  app.getHttpAdapter().getInstance().addHook('onRequest', async (request: any, response: any) => {
    response.header('Cache-Control', 'no-store');
    const pathname = request.url.split('?')[0];
    if (pathname === '/api/v1/public/map/overview') {
      const now = Date.now();
      publicMapRequests.prune(now);
      const entry = publicMapRequests.get(request.ip) ?? { count: 0, resetAt: now + 60_000 };
      entry.count++;
      publicMapRequests.set(request.ip, entry, now);
      if (entry.count > 60) {
        return response.code(429).header('Retry-After', Math.max(1, Math.ceil((entry.resetAt - now) / 1000)))
          .send({ code: 'RATE_LIMITED', message: 'Có quá nhiều yêu cầu xem bản đồ công khai. Vui lòng thử lại sau.' });
      }
      return;
    }
    if (!authRateLimitedPaths.has(pathname)) return;
    const now = Date.now();
    authRequests.prune(now);
    const entry = authRequests.get(request.ip) ?? { count: 0, resetAt: now + 60_000 };
    entry.count++; authRequests.set(request.ip, entry, now);
    if (entry.count > config.LOGIN_ATTEMPTS_PER_MINUTE) {
      return response.code(429).header('Retry-After', Math.max(1, Math.ceil((entry.resetAt-now)/1000)))
        .send({ code: 'RATE_LIMITED', message: 'Có quá nhiều lần thao tác. Hãy thử lại sau.' });
    }
  });
  await app.init();
  await app.getHttpAdapter().getInstance().ready();
  return app;
}
