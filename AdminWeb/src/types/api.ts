export type Role = 'citizen' | 'rescue' | 'admin';

export const ADMIN_PERMISSIONS = [
  'requests:read',
  'requests:review',
  'teams:manage',
  'accounts:manage',
  'settings:manage',
  'audit:read',
  'reports:export',
] as const;

export type AdminPermission = (typeof ADMIN_PERMISSIONS)[number];

export interface Actor {
  id: string;
  phone: string | null;
  email: string | null;
  displayName: string;
  role: Role;
  permissions: string[];
  verified: boolean;
  teamApproved: boolean;
  testAccount?: boolean;
}

export interface PagedResponse<T> {
  items: T[];
  nextCursor: string | null;
  total?: number;
}

export interface RequestSummary {
  id: string;
  stage: 'waiting' | 'accepted' | 'completed' | 'cancelled';
  verification: 'pending' | 'valid' | 'needs_info' | 'invalid';
  revision: number;
  types: string[];
  people: number;
  urgency: string;
  isEmergency: boolean;
  legalBasis: string;
  address?: string;
  contact?: { name: string; phone: string };
  createdAt: string;
  updatedAt: string;
}

export interface RequestDetail extends RequestSummary {
  data: {
    types: string[];
    people: number;
    elderly?: number;
    children?: number;
    disabled?: number;
    special?: number;
    specialNotes?: string;
    description: string;
    urgency: string;
    address: string;
    landmark?: string;
    latitude: number;
    longitude: number;
    locationSource?: string;
  };
  reviewReason: string;
  clientActionAt: string;
  receivedAt: string;
  evidence: Array<{ id: string; byteLength: number; capturedAt: string }>;
  completionEvidence: Array<{ id: string; byteLength: number; capturedAt: string }>;
  outcome: {
    peopleReached: number | null;
    deliveredItems: Array<{ type?: string; quantity?: string; unit?: string }>;
    notes: string;
    teamName: string | null;
    completedAt: string;
  } | null;
  feedback: {
    id: string;
    confirmedReceived: boolean;
    rating: number | null;
    comment: string;
    createdAt: string;
  } | null;
  history: Array<{
    id: string;
    action: string;
    revision: number;
    details: Record<string, unknown>;
    at: string;
  }>;
  historyNextCursor: string | null;
  reports: Array<{ id: string; reason: string; at: string }>;
  reportsNextCursor: string | null;
}

export interface SimilarCandidate {
  id: string;
  description: string;
  sameCoordinates: boolean;
  sharedWords: number;
  contentSimilarity: number;
  distanceMetres: number;
}

export interface AdminDashboardData {
  generatedAt: string;
  totals: {
    totalRequests: number;
    waiting: number;
    pendingVerification: number;
    needsInfo: number;
    emergencyOpen: number;
    active: number;
    accepted: number;
    travelling: number;
    arrived: number;
    completed: number;
    cancelled: number;
    invalid: number;
    pendingTeams: number;
    approvedTeams: number;
  };
  byUrgency: Array<{ urgency: string; total: number; openCount: number }>;
  byArea: Array<{ area: string; total: number; openCount: number; completedCount: number }>;
  priorityQueue: Array<{
    id: string;
    status: string;
    verification: string;
    urgency: string;
    isEmergency: boolean;
    people: number;
    types: string[];
    region: string;
    teamName: string | null;
    createdAt: string;
  }>;
}

export interface AdminStatisticsData {
  generatedAt: string;
  days: number | null;
  totals: {
    totalRequests: number;
    completed: number;
    incomplete: number;
    cancelled: number;
    invalid: number;
    requestedPeople: number;
    recordedPeopleReached: number;
    recordedPeopleCases: number;
    citizenConfirmedCount: number;
  };
  timings: {
    avgAcceptMinutes: number | null;
    avgCompletionMinutes: number | null;
  };
  byType: Array<{ type: string; total: number }>;
  byArea: Array<{ area: string; total: number; completed: number; pending: number }>;
}

export interface TeamDocument {
  id: string;
  title: string;
  originalName: string;
  mimeType: string;
  byteLength: number;
  createdAt: string;
}

export interface RescueTeamSummary {
  accountId: string;
  teamName: string;
  leaderName: string;
  leaderIdNumber: string;
  contactPhone: string;
  province: string;
  communes: string[];
  memberCount: number;
  vehicles: string;
  supplies: string;
  capabilities: string;
  status: 'pending' | 'approved' | 'rejected' | 'suspended';
  reviewReason: string;
  reviewedAt: string | null;
  createdAt: string;
  updatedAt: string;
  documentCount?: number;
  phoneVerified?: boolean;
  locked?: boolean;
  documents: TeamDocument[];
}

export interface ManagedAccount {
  id: string;
  phone: string | null;
  email: string | null;
  displayName: string;
  role: Role;
  permissions: string[];
  verified: boolean;
  locked: boolean;
  lockedAt?: string | null;
  teamApproved: boolean;
  teamStatus?: string | null;
  createdAt: string;
}

export interface HazardZone {
  id: string;
  kind: 'flood_zone' | 'road_blocked';
  severity: 'light' | 'severe' | 'danger';
  title: string;
  description: string;
  province: string;
  latitude: number;
  longitude: number;
  radiusMetres: number;
  evidenceIds: string[];
  active: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface MapOverviewData {
  heatPoints: Array<{
    latitude: number;
    longitude: number;
    requestCount: number;
    peopleCount: number;
    urgency: string;
  }>;
  hazards: HazardZone[];
  generatedAt: string;
}

export interface OtpLimits {
  maxSendsPerHour: number;
  maxSendsPerDay: number;
  resendCooldownSeconds: number;
  ttlMinutes: number;
  maxVerifyAttempts: number;
}

export interface SmsSettings {
  maxPerHour: number;
  maxPerDay: number;
  requirePin: boolean;
  gatewayPhone: string;
  webhookEnabled: boolean;
  otpEnabled: boolean;
  gatewayApiUrl: string;
  gatewayUsername: string;
  hasGatewayPassword: boolean;
  gatewaySimNumber: 1 | 2 | null;
  sendReplies: boolean;
  webhookMode: 'none' | 'simulator' | 'webhook';
  webhookSecretConfigured: boolean;
}

export interface SmsSettingsUpdateInput {
  maxPerHour: number;
  maxPerDay: number;
  requirePin: boolean;
  gatewayPhone: string;
  webhookEnabled: boolean;
  otpEnabled: boolean;
  gatewayApiUrl: string;
  gatewayUsername: string;
  gatewayPassword?: string;
  clearGatewayPassword?: boolean;
  gatewaySimNumber: 1 | 2 | null;
  sendReplies: boolean;
}

export interface SmsQueueItem {
  id: string;
  phone: string;
  body: string;
  status: string;
  errorCode: string | null;
  errorReason: string | null;
  requestId: string | null;
  createdAt: string;
}

export interface OfflineConflictItem {
  id: string;
  taskId: string;
  rescuerId: string;
  rescuerName: string;
  rescuerPhone: string | null;
  action: string;
  conflictReason: string;
  resolutionStatus: 'open' | 'resolved';
  resolutionNote: string | null;
  currentStage: string | null;
  createdAt: string;
}

export interface UnifiedAuditItem {
  id: string;
  source: 'admin' | 'dispatch';
  action: string;
  reason: string;
  requestId: string | null;
  actorName: string;
  targetName: string;
  createdAt: string;
}
