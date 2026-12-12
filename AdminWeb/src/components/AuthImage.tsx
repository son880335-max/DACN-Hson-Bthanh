import { useEffect, useState } from 'react';
import { ImageOff, Loader2, Maximize2, X } from 'lucide-react';
import { fetchAuthorizedBlob } from '../lib/api';

interface AuthImageProps {
  path: string;
  alt: string;
  className?: string;
}

export function AuthImage({ path, alt, className = 'h-24 w-24' }: AuthImageProps) {
  const [src, setSrc] = useState<string | null>(null);
  const [error, setError] = useState(false);
  const [lightboxOpen, setLightboxOpen] = useState(false);

  useEffect(() => {
    let active = true;
    let objectUrl: string | null = null;
    setSrc(null);
    setError(false);

    fetchAuthorizedBlob(path)
      .then(({ blob }) => {
        if (!active) return;
        objectUrl = URL.createObjectURL(blob);
        setSrc(objectUrl);
      })
      .catch(() => {
        if (active) setError(true);
      });

    return () => {
      active = false;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [path]);

  if (error) {
    return (
      <div
        className={`flex items-center justify-center rounded-lg border border-slate-200 bg-slate-100 text-slate-400 ${className}`}
        title="Không tải được ảnh"
      >
        <ImageOff className="h-5 w-5" />
      </div>
    );
  }

  if (!src) {
    return (
      <div
        className={`flex items-center justify-center rounded-lg border border-slate-200 bg-slate-100 text-slate-400 ${className}`}
      >
        <Loader2 className="h-5 w-5 animate-spin" />
      </div>
    );
  }

  return (
    <>
      <button
        type="button"
        onClick={() => setLightboxOpen(true)}
        className={`group relative overflow-hidden rounded-lg border border-slate-200 bg-slate-900 ${className}`}
        title="Bấm để xem ảnh lớn"
      >
        <img src={src} alt={alt} className="h-full w-full object-cover transition group-hover:opacity-90" />
        <span className="absolute right-1.5 bottom-1.5 rounded bg-black/60 p-1 text-white opacity-0 transition group-hover:opacity-100">
          <Maximize2 className="h-3.5 w-3.5" />
        </span>
      </button>

      {lightboxOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 p-4"
          onClick={() => setLightboxOpen(false)}
        >
          <button
            type="button"
            onClick={() => setLightboxOpen(false)}
            className="absolute top-4 right-4 rounded-full bg-white/15 p-2 text-white hover:bg-white/25"
            aria-label="Đóng ảnh"
          >
            <X className="h-6 w-6" />
          </button>
          <img
            src={src}
            alt={alt}
            onClick={e => e.stopPropagation()}
            className="max-h-[88vh] max-w-[92vw] rounded-lg object-contain shadow-2xl"
          />
        </div>
      )}
    </>
  );
}
