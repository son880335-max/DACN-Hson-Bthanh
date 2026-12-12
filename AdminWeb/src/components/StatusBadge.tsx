interface BadgeProps {
  label: string;
  tone?: 'slate' | 'teal' | 'amber' | 'red' | 'emerald' | 'indigo';
}

const TONES: Record<NonNullable<BadgeProps['tone']>, string> = {
  slate: 'bg-slate-100 text-slate-700 ring-slate-200',
  teal: 'bg-teal-50 text-teal-800 ring-teal-200',
  amber: 'bg-amber-50 text-amber-800 ring-amber-200',
  red: 'bg-red-50 text-red-700 ring-red-200',
  emerald: 'bg-emerald-50 text-emerald-800 ring-emerald-200',
  indigo: 'bg-indigo-50 text-indigo-800 ring-indigo-200',
};

export function StatusBadge({ label, tone = 'slate' }: BadgeProps) {
  return (
    <span
      className={`inline-flex items-center rounded-md px-2 py-0.5 text-xs font-semibold ring-1 ring-inset ${TONES[tone]}`}
    >
      {label}
    </span>
  );
}

export function stageTone(stage: string): NonNullable<BadgeProps['tone']> {
  switch (stage) {
    case 'completed':
      return 'emerald';
    case 'accepted':
      return 'teal';
    case 'cancelled':
      return 'slate';
    default:
      return 'amber';
  }
}

export function verificationTone(v: string): NonNullable<BadgeProps['tone']> {
  switch (v) {
    case 'valid':
      return 'emerald';
    case 'needs_info':
      return 'amber';
    case 'invalid':
      return 'red';
    default:
      return 'slate';
  }
}

export function teamStatusTone(status: string): NonNullable<BadgeProps['tone']> {
  switch (status) {
    case 'approved':
      return 'emerald';
    case 'rejected':
    case 'suspended':
      return 'red';
    default:
      return 'amber';
  }
}
