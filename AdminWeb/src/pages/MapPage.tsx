import { useCallback, useEffect, useRef, useState } from 'react';
import maplibregl from 'maplibre-gl';
import { AlertTriangle, Crosshair, MapPin, Plus, RefreshCw, Trash2, Upload, X } from 'lucide-react';
import { AuthImage } from '../components/AuthImage';
import { useAuth } from '../components/AuthProvider';
import { PaginationBar } from '../components/PaginationBar';
import { StatusBadge } from '../components/StatusBadge';
import { adminApi, ApiClientError } from '../lib/api';
import {
  findProvinceForCoordinates,
  formatDateTime,
  vietnamProvinceBounds,
  vietnamProvinces,
} from '../lib/vietnam';
import type { HazardZone, MapOverviewData } from '../types/api';

const SEVERITY_LABELS: Record<string, string> = {
  light: 'Ngập nhẹ',
  severe: 'Ngập sâu / Nghiêm trọng',
  danger: 'Nguy hiểm / Chia cắt',
};

const KIND_LABELS: Record<string, string> = {
  flood_zone: 'Vùng ngập lụt',
  road_blocked: 'Đường bị chia cắt / sạt lở',
};

function severityColorHex(severity: string): string {
  switch (severity) {
    case 'danger':
      return '#dc2626';
    case 'severe':
      return '#ea580c';
    default:
      return '#eab308';
  }
}

function createCircleRing(lat: number, lon: number, radiusMetres: number, steps = 40): number[][] {
  const safeRadius = Math.max(150, Math.min(50000, radiusMetres));
  const latRad = (lat * Math.PI) / 180;
  const degLat = safeRadius / 111320;
  const degLon = safeRadius / (111320 * Math.max(0.1, Math.abs(Math.cos(latRad))));
  const ring: number[][] = [];
  for (let i = 0; i <= steps; i++) {
    const theta = (2 * Math.PI * i) / steps;
    ring.push([lon + degLon * Math.cos(theta), lat + degLat * Math.sin(theta)]);
  }
  return ring;
}

export function MapPage() {
  const { hasPermission } = useAuth();
  const canCreate = hasPermission('requests:review');

  const mapContainerRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<maplibregl.Map | null>(null);
  const draftMarkerRef = useRef<maplibregl.Marker | null>(null);
  const pinModeRef = useRef(false);

  const [mapReady, setMapReady] = useState(false);
  const [overview, setOverview] = useState<MapOverviewData | null>(null);
  const [hazards, setHazards] = useState<HazardZone[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [cursorStack, setCursorStack] = useState<(string | undefined)[]>([undefined]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [province, setProvince] = useState('');
  const [severityFilter, setSeverityFilter] = useState('');
  const [includeInactive, setIncludeInactive] = useState(true);
  const [selectedHazard, setSelectedHazard] = useState<HazardZone | null>(null);

  // Ghim trực tiếp trên bản đồ
  const [pinMode, setPinMode] = useState(false);
  const [draftPin, setDraftPin] = useState<{ lat: number; lon: number } | null>(null);
  const [newKind, setNewKind] = useState<'road_blocked' | 'flood_zone'>('flood_zone');
  const [newSeverity, setNewSeverity] = useState<'light' | 'severe' | 'danger'>('danger');
  const [newTitle, setNewTitle] = useState('');
  const [newDesc, setNewDesc] = useState('');
  const [newRadius, setNewRadius] = useState(500);
  const [photoFile, setPhotoFile] = useState<File | null>(null);
  const [saving, setSaving] = useState(false);

  const hazardsRef = useRef<HazardZone[]>([]);
  useEffect(() => {
    hazardsRef.current = overview?.hazards ?? [];
  }, [overview]);

  useEffect(() => {
    pinModeRef.current = pinMode;
    const canvas = mapRef.current?.getCanvas();
    if (canvas) {
      canvas.style.cursor = pinMode ? 'crosshair' : '';
    }
  }, [pinMode]);

  const loadData = useCallback(
    async (before?: string, stackOverride?: (string | undefined)[]) => {
      setLoading(true);
      setError(null);
      try {
        const [ov, hz] = await Promise.all([
          adminApi.mapOverview({
            province: province || undefined,
            severity: severityFilter || undefined,
          }),
          adminApi.listHazards({
            includeInactive,
            province: province || undefined,
            before,
          }),
        ]);
        setOverview(ov);
        setHazards(hz.items);
        setNextCursor(hz.nextCursor);
        setTotal(hz.total ?? null);
        if (stackOverride) setCursorStack(stackOverride);
      } catch (err) {
        setError(err instanceof ApiClientError ? err.message : 'Chưa tải được dữ liệu bản đồ.');
      } finally {
        setLoading(false);
      }
    },
    [province, severityFilter, includeInactive],
  );

  useEffect(() => {
    void loadData(undefined, [undefined]);
  }, [loadData]);

  // Khởi tạo MapLibre GL JS với lớp vùng ngập Polygon + nhãn chủ quyền Hoàng Sa / Trường Sa
  useEffect(() => {
    if (!mapContainerRef.current || mapRef.current) return;

    const map = new maplibregl.Map({
      container: mapContainerRef.current,
      style: '/vietnam_liberty_style.json',
      center: [107.6, 15.8],
      zoom: 5.2,
      attributionControl: false,
    });
    map.addControl(new maplibregl.NavigationControl(), 'top-right');

    map.on('load', async () => {
      try {
        const sovRes = await fetch('/vietnam_sovereignty.geojson');
        const sovJson = await sovRes.json();
        map.addSource('vn-sovereignty', { type: 'geojson', data: sovJson });
        map.addLayer({
          id: 'vn-sovereignty-labels',
          type: 'symbol',
          source: 'vn-sovereignty',
          layout: {
            'text-field': ['get', 'name'],
            'text-size': ['match', ['get', 'kind'], 'archipelago_label', 12, 'sea_label', 13, 10],
            'text-allow-overlap': true,
          },
          paint: {
            'text-color': '#0f4c81',
            'text-halo-color': '#ffffff',
            'text-halo-width': 1.8,
          },
        });
      } catch {
        // Ignore optional overlay failure
      }

      map.addSource('hazard-polygons', {
        type: 'geojson',
        data: { type: 'FeatureCollection', features: [] },
      });
      map.addLayer({
        id: 'hazard-polygons-fill',
        type: 'fill',
        source: 'hazard-polygons',
        paint: {
          'fill-color': ['get', 'color'],
          'fill-opacity': ['case', ['==', ['get', 'selected'], true], 0.48, 0.3],
        },
      });
      map.addLayer({
        id: 'hazard-polygons-outline',
        type: 'line',
        source: 'hazard-polygons',
        paint: {
          'line-color': ['get', 'color'],
          'line-width': ['case', ['==', ['get', 'selected'], true], 3.5, 2.2],
          'line-opacity': 0.92,
        },
      });

      map.addSource('heat-points', {
        type: 'geojson',
        data: { type: 'FeatureCollection', features: [] },
      });
      map.addLayer({
        id: 'heat-points-circle',
        type: 'circle',
        source: 'heat-points',
        paint: {
          'circle-radius': ['interpolate', ['linear'], ['get', 'requestCount'], 1, 9, 20, 22],
          'circle-color': ['match', ['get', 'urgency'], 'Khẩn cấp', '#dc2626', 'Cao', '#ea580c', '#0d9488'],
          'circle-opacity': 0.72,
          'circle-stroke-width': 2,
          'circle-stroke-color': '#ffffff',
        },
      });

      map.addSource('hazard-zones', {
        type: 'geojson',
        data: { type: 'FeatureCollection', features: [] },
      });
      map.addLayer({
        id: 'hazard-zones-halo',
        type: 'circle',
        source: 'hazard-zones',
        paint: {
          'circle-radius': 16,
          'circle-color': ['get', 'color'],
          'circle-opacity': 0.28,
        },
      });
      map.addLayer({
        id: 'hazard-zones-circle',
        type: 'circle',
        source: 'hazard-zones',
        paint: {
          'circle-radius': 7.5,
          'circle-color': ['get', 'color'],
          'circle-opacity': 1,
          'circle-stroke-width': 2.2,
          'circle-stroke-color': '#ffffff',
        },
      });
      map.addLayer({
        id: 'hazard-zones-labels',
        type: 'symbol',
        source: 'hazard-zones',
        layout: {
          'text-field': ['get', 'title'],
          'text-size': 11,
          'text-offset': [0, 1.5],
          'text-anchor': 'top',
          'text-optional': true,
        },
        paint: {
          'text-color': '#1e293b',
          'text-halo-color': '#ffffff',
          'text-halo-width': 1.8,
        },
      });

      map.addSource('draft-hazard', {
        type: 'geojson',
        data: { type: 'FeatureCollection', features: [] },
      });
      map.addLayer({
        id: 'draft-hazard-fill',
        type: 'fill',
        source: 'draft-hazard',
        paint: {
          'fill-color': ['get', 'color'],
          'fill-opacity': 0.32,
        },
      });
      map.addLayer({
        id: 'draft-hazard-outline',
        type: 'line',
        source: 'draft-hazard',
        paint: {
          'line-color': ['get', 'color'],
          'line-width': 2.5,
          'line-dasharray': [2, 2],
        },
      });

      map.on('click', e => {
        if (pinModeRef.current) {
          setDraftPin({ lat: e.lngLat.lat, lon: e.lngLat.lng });
          return;
        }
        const hit = map.queryRenderedFeatures(e.point, {
          layers: ['hazard-zones-circle', 'hazard-polygons-fill'],
        });
        const id = hit[0]?.properties?.id as string | undefined;
        if (id) {
          const found = hazardsRef.current.find(h => h.id === id);
          if (found) setSelectedHazard(found);
        }
      });

      for (const layerId of ['hazard-zones-circle', 'hazard-polygons-fill']) {
        map.on('mouseenter', layerId, () => {
          if (!pinModeRef.current) map.getCanvas().style.cursor = 'pointer';
        });
        map.on('mouseleave', layerId, () => {
          map.getCanvas().style.cursor = pinModeRef.current ? 'crosshair' : '';
        });
      }

      setMapReady(true);
    });

    mapRef.current = map;
    return () => {
      draftMarkerRef.current?.remove();
      draftMarkerRef.current = null;
      map.remove();
      mapRef.current = null;
      setMapReady(false);
    };
  }, []);

  // Đồng bộ vùng ngập Polygon + marker điểm nguy hiểm + cụm yêu cầu
  useEffect(() => {
    const map = mapRef.current;
    if (!map || !mapReady || !overview) return;

    const heatSrc = map.getSource('heat-points') as maplibregl.GeoJSONSource | undefined;
    if (heatSrc) {
      heatSrc.setData({
        type: 'FeatureCollection',
        features: overview.heatPoints.map(p => ({
          type: 'Feature',
          geometry: { type: 'Point', coordinates: [p.longitude, p.latitude] },
          properties: {
            requestCount: p.requestCount,
            peopleCount: p.peopleCount,
            urgency: p.urgency,
          },
        })),
      });
    }

    const polySrc = map.getSource('hazard-polygons') as maplibregl.GeoJSONSource | undefined;
    if (polySrc) {
      polySrc.setData({
        type: 'FeatureCollection',
        features: overview.hazards.map(h => ({
          type: 'Feature',
          geometry: {
            type: 'Polygon',
            coordinates: [createCircleRing(h.latitude, h.longitude, h.radiusMetres)],
          },
          properties: {
            id: h.id,
            title: h.title,
            severity: h.severity,
            color: severityColorHex(h.severity),
            selected: selectedHazard?.id === h.id,
          },
        })),
      });
    }

    const hazSrc = map.getSource('hazard-zones') as maplibregl.GeoJSONSource | undefined;
    if (hazSrc) {
      hazSrc.setData({
        type: 'FeatureCollection',
        features: overview.hazards.map(h => ({
          type: 'Feature',
          geometry: { type: 'Point', coordinates: [h.longitude, h.latitude] },
          properties: {
            id: h.id,
            title: h.title,
            severity: h.severity,
            color: severityColorHex(h.severity),
          },
        })),
      });
    }
  }, [overview, mapReady, selectedHazard]);

  // Đồng bộ ghim nháp & vòng tròn bán kính xem trước
  useEffect(() => {
    const map = mapRef.current;
    if (!map || !mapReady) return;

    const draftSrc = map.getSource('draft-hazard') as maplibregl.GeoJSONSource | undefined;
    if (!pinMode || !draftPin) {
      draftMarkerRef.current?.remove();
      draftMarkerRef.current = null;
      draftSrc?.setData({ type: 'FeatureCollection', features: [] });
      return;
    }

    if (!draftMarkerRef.current) {
      const marker = new maplibregl.Marker({ color: '#dc2626', draggable: true })
        .setLngLat([draftPin.lon, draftPin.lat])
        .addTo(map);
      marker.on('dragend', () => {
        const pos = marker.getLngLat();
        setDraftPin({ lat: pos.lat, lon: pos.lng });
      });
      draftMarkerRef.current = marker;
    } else {
      draftMarkerRef.current.setLngLat([draftPin.lon, draftPin.lat]);
    }

    draftSrc?.setData({
      type: 'FeatureCollection',
      features: [
        {
          type: 'Feature',
          geometry: {
            type: 'Polygon',
            coordinates: [createCircleRing(draftPin.lat, draftPin.lon, newRadius)],
          },
          properties: {
            color: severityColorHex(newSeverity),
          },
        },
      ],
    });
  }, [pinMode, draftPin, newRadius, newSeverity, mapReady]);

  // Di chuyển khung nhìn khi lọc tỉnh
  useEffect(() => {
    const map = mapRef.current;
    if (!map || !mapReady || !province) return;
    const b = vietnamProvinceBounds[province];
    if (b) {
      map.fitBounds(
        [
          [b.minLon, b.minLat],
          [b.maxLon, b.maxLat],
        ],
        { padding: 36, duration: 700 },
      );
    }
  }, [province, mapReady]);

  function startPinning() {
    setError(null);
    setSelectedHazard(null);
    setPinMode(true);
    const c = mapRef.current?.getCenter();
    setDraftPin({
      lat: c ? c.lat : 16.0544,
      lon: c ? c.lng : 108.2022,
    });
  }

  function cancelPinning() {
    setPinMode(false);
    setDraftPin(null);
    setNewTitle('');
    setNewDesc('');
    setPhotoFile(null);
  }

  async function handleCreateHazard(e: React.FormEvent) {
    e.preventDefault();
    if (!draftPin) {
      setError('Vui lòng chạm vào bản đồ để ghim vị trí.');
      return;
    }
    setSaving(true);
    setError(null);
    try {
      const evidenceIds: string[] = [];
      if (photoFile) {
        const up = await adminApi.uploadHazardEvidence(photoFile);
        evidenceIds.push(up.id);
      }
      const created = await adminApi.createHazard({
        kind: newKind,
        severity: newSeverity,
        title: newTitle.trim(),
        description: newDesc.trim(),
        province: '',
        latitude: draftPin.lat,
        longitude: draftPin.lon,
        radiusMetres: newRadius,
        evidenceIds,
      });
      cancelPinning();
      setSelectedHazard(created);
      await loadData(undefined, [undefined]);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tạo được điểm cảnh báo.');
    } finally {
      setSaving(false);
    }
  }

  async function toggleHazardActive(h: HazardZone) {
    try {
      await adminApi.updateHazard(h.id, { active: !h.active });
      await loadData(cursorStack[cursorStack.length - 1]);
      if (selectedHazard?.id === h.id) {
        setSelectedHazard({ ...h, active: !h.active });
      }
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không cập nhật được trạng thái vùng ngập.');
    }
  }

  const detectedProvince = draftPin ? findProvinceForCoordinates(draftPin.lat, draftPin.lon) : '';

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Bản đồ Điều phối & Điểm nguy hiểm</h1>
          <p className="text-sm text-slate-500">
            Vùng ngập nổi màu trực tiếp trên bản đồ; bấm <strong>Ghim điểm ngập</strong> để chạm chọn tọa độ không cần nhập tay.
          </p>
        </div>
        <div className="flex gap-2">
          <button
            type="button"
            onClick={() => loadData(cursorStack[cursorStack.length - 1])}
            className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
          >
            <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
            Tải lại
          </button>
          {canCreate && !pinMode && (
            <button
              type="button"
              onClick={startPinning}
              className="inline-flex items-center gap-1.5 rounded-xl bg-red-600 px-4 py-2 text-sm font-semibold text-white hover:bg-red-700"
            >
              <Plus className="h-4 w-4" />
              Ghim điểm ngập
            </button>
          )}
          {pinMode && (
            <button
              type="button"
              onClick={cancelPinning}
              className="inline-flex items-center gap-1.5 rounded-xl border border-slate-300 bg-white px-4 py-2 text-sm font-semibold text-slate-700 hover:bg-slate-100"
            >
              <X className="h-4 w-4" />
              Hủy ghim
            </button>
          )}
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3.5 shadow-xs">
        <select
          value={province}
          onChange={e => setProvince(e.target.value)}
          className="rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
        >
          <option value="">Tất cả 34 Tỉnh / Thành phố</option>
          {vietnamProvinces.map(p => (
            <option key={p} value={p}>{p}</option>
          ))}
        </select>

        <select
          value={severityFilter}
          onChange={e => setSeverityFilter(e.target.value)}
          className="rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
        >
          <option value="">Tất cả mức độ cảnh báo</option>
          <option value="danger">Nguy hiểm / Chia cắt</option>
          <option value="severe">Ngập sâu / Nghiêm trọng</option>
          <option value="light">Ngập nhẹ</option>
        </select>

        <label className="flex items-center gap-2 text-sm text-slate-700">
          <input
            type="checkbox"
            checked={includeInactive}
            onChange={e => setIncludeInactive(e.target.checked)}
            className="h-4 w-4 rounded accent-teal-700"
          />
          Hiển thị cả điểm đã tắt
        </label>

        <div className="ml-auto flex flex-wrap items-center gap-3 text-xs text-slate-600">
          <span className="inline-flex items-center gap-1.5"><span className="h-3 w-3 rounded-full bg-red-600" /> Nguy hiểm</span>
          <span className="inline-flex items-center gap-1.5"><span className="h-3 w-3 rounded-full bg-orange-600" /> Ngập sâu</span>
          <span className="inline-flex items-center gap-1.5"><span className="h-3 w-3 rounded-full bg-yellow-500" /> Ngập nhẹ</span>
          <span className="inline-flex items-center gap-1.5"><span className="h-3 w-3 rounded-full bg-teal-600" /> Cụm yêu cầu ({overview?.heatPoints.length ?? 0})</span>
        </div>
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      <div className="grid gap-4 lg:grid-cols-12">
        <div className={`relative overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs ${pinMode || selectedHazard ? 'lg:col-span-8' : 'lg:col-span-12'}`}>
          {pinMode && (
            <div className="pointer-events-none absolute top-3 left-3 z-10 flex items-center gap-2 rounded-xl bg-slate-900/90 px-3.5 py-2 text-xs font-medium text-white shadow-lg">
              <Crosshair className="h-4 w-4 text-red-400" />
              Chạm lên bản đồ hoặc kéo ghim đỏ để chọn đúng vùng ngập
            </div>
          )}
          <div ref={mapContainerRef} className="h-[460px] w-full" />
        </div>

        {pinMode && (
          <div className="lg:col-span-4">
            <form onSubmit={handleCreateHazard} className="rounded-2xl border-2 border-red-200 bg-white p-4 shadow-sm space-y-3 text-sm">
              <div className="flex items-center justify-between border-b border-slate-100 pb-2">
                <h2 className="flex items-center gap-1.5 text-base font-bold text-slate-900">
                  <MapPin className="h-4 w-4 text-red-600" />
                  Ghim vùng ngập mới
                </h2>
                <button type="button" onClick={cancelPinning} className="text-slate-400 hover:text-slate-600">
                  <X className="h-4 w-4" />
                </button>
              </div>

              <div className="rounded-xl bg-slate-50 px-3 py-2 text-xs">
                <div className="font-semibold text-slate-800">
                  {detectedProvince || 'Chạm bản đồ để ghim tọa độ'}
                </div>
                {draftPin && (
                  <div className="mt-0.5 font-mono text-[11px] text-slate-500">
                    {draftPin.lat.toFixed(5)}, {draftPin.lon.toFixed(5)}
                  </div>
                )}
              </div>

              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Loại cảnh báo</label>
                <div className="grid grid-cols-2 gap-1.5">
                  {[
                    { id: 'flood_zone', label: 'Vùng ngập sâu' },
                    { id: 'road_blocked', label: 'Đường chia cắt' },
                  ].map(item => (
                    <button
                      key={item.id}
                      type="button"
                      onClick={() => setNewKind(item.id as 'flood_zone' | 'road_blocked')}
                      className={`rounded-lg border px-2 py-1.5 text-xs font-semibold ${
                        newKind === item.id ? 'border-slate-900 bg-slate-900 text-white' : 'border-slate-200 text-slate-700'
                      }`}
                    >
                      {item.label}
                    </button>
                  ))}
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Mức độ</label>
                <div className="grid grid-cols-3 gap-1.5">
                  {[
                    { id: 'danger', label: 'Nguy hiểm' },
                    { id: 'severe', label: 'Ngập sâu' },
                    { id: 'light', label: 'Ngập nhẹ' },
                  ].map(item => (
                    <button
                      key={item.id}
                      type="button"
                      onClick={() => setNewSeverity(item.id as 'danger' | 'severe' | 'light')}
                      className={`rounded-lg border px-2 py-1.5 text-xs font-semibold ${
                        newSeverity === item.id ? 'border-red-600 bg-red-600 text-white' : 'border-slate-200 text-slate-700'
                      }`}
                    >
                      {item.label}
                    </button>
                  ))}
                </div>
              </div>

              <div>
                <div className="mb-1 flex items-center justify-between text-xs font-semibold text-slate-700">
                  <span>Bán kính vùng ngập</span>
                  <span className="text-red-700">{newRadius >= 1000 ? `${(newRadius / 1000).toFixed(1)} km` : `${newRadius} m`}</span>
                </div>
                <div className="flex flex-wrap gap-1.5">
                  {[200, 500, 1000, 2000, 5000].map(r => (
                    <button
                      key={r}
                      type="button"
                      onClick={() => setNewRadius(r)}
                      className={`rounded-lg px-2.5 py-1 text-xs font-semibold ${
                        newRadius === r ? 'bg-teal-700 text-white' : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                      }`}
                    >
                      {r >= 1000 ? `${r / 1000}km` : `${r}m`}
                    </button>
                  ))}
                </div>
              </div>

              <div>
                <input
                  type="text"
                  value={newTitle}
                  onChange={e => setNewTitle(e.target.value)}
                  placeholder="Tên điểm ngập (để trống để tự đặt)"
                  className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-xs focus:border-teal-600 focus:outline-none"
                />
              </div>

              <div>
                <textarea
                  rows={2}
                  value={newDesc}
                  onChange={e => setNewDesc(e.target.value)}
                  placeholder="Ghi chú mức nước / tình trạng đường (tùy chọn)..."
                  className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-xs focus:border-teal-600 focus:outline-none"
                />
              </div>

              <label className="flex cursor-pointer items-center gap-2 rounded-xl border border-dashed border-slate-300 px-3 py-2 text-xs text-slate-600 hover:bg-slate-50">
                <Upload className="h-4 w-4 text-teal-700" />
                <span className="truncate">{photoFile ? photoFile.name : 'Đính kèm ảnh hiện trường (tùy chọn)'}</span>
                <input type="file" accept="image/*" className="hidden" onChange={e => setPhotoFile(e.target.files?.[0] ?? null)} />
              </label>

              <button
                type="submit"
                disabled={saving || !draftPin}
                className="w-full rounded-xl bg-red-600 py-2.5 text-xs font-bold text-white hover:bg-red-700 disabled:opacity-50"
              >
                {saving ? 'Đang tạo điểm ngập...' : 'Xác nhận ghim điểm ngập'}
              </button>
            </form>
          </div>
        )}

        {!pinMode && selectedHazard && (
          <div className="lg:col-span-4">
            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs space-y-3">
              <div className="flex items-start justify-between">
                <div>
                  <h3 className="flex items-center gap-1.5 text-base font-bold text-slate-900">
                    <AlertTriangle className="h-4 w-4 text-red-600" />
                    {selectedHazard.title}
                  </h3>
                  <p className="text-xs text-slate-500">{selectedHazard.province || 'Chưa rõ tỉnh'}</p>
                </div>
                <button type="button" onClick={() => setSelectedHazard(null)} className="text-slate-400 hover:text-slate-600">
                  <X className="h-5 w-5" />
                </button>
              </div>
              <div className="rounded-xl bg-slate-50 p-3 text-xs space-y-1">
                <div>Loại: <strong>{KIND_LABELS[selectedHazard.kind] ?? selectedHazard.kind}</strong></div>
                <div>Tọa độ: {selectedHazard.latitude.toFixed(5)}, {selectedHazard.longitude.toFixed(5)} (bán kính {selectedHazard.radiusMetres}m)</div>
                {selectedHazard.description && <p className="pt-1 text-slate-700">{selectedHazard.description}</p>}
              </div>
              {selectedHazard.evidenceIds.length > 0 && (
                <div>
                  <div className="mb-1.5 text-xs font-bold uppercase text-slate-500">Ảnh hiện trường ({selectedHazard.evidenceIds.length})</div>
                  <div className="flex flex-wrap gap-2">
                    {selectedHazard.evidenceIds.map(id => (
                      <AuthImage key={id} path={`/evidence/${id}?thumbnail=1`} alt="Ảnh điểm nguy hiểm" />
                    ))}
                  </div>
                </div>
              )}
              {canCreate && (
                <button
                  type="button"
                  onClick={() => toggleHazardActive(selectedHazard)}
                  className={`inline-flex w-full items-center justify-center gap-1.5 rounded-xl py-2 text-xs font-semibold ${
                    selectedHazard.active
                      ? 'bg-slate-200 text-slate-800 hover:bg-slate-300'
                      : 'bg-teal-700 text-white hover:bg-teal-800'
                  }`}
                >
                  <Trash2 className="h-3.5 w-3.5" />
                  {selectedHazard.active ? 'Ẩn / Tắt cảnh báo này' : 'Kích hoạt lại cảnh báo'}
                </button>
              )}
            </div>
          </div>
        )}
      </div>

      <div>
        <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                <tr>
                  <th className="px-4 py-3">Tiêu đề cảnh báo</th>
                  <th className="px-4 py-3">Khu vực</th>
                  <th className="px-4 py-3">Mức độ</th>
                  <th className="px-4 py-3">Trạng thái</th>
                  <th className="px-4 py-3">Cập nhật</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {hazards.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="px-4 py-8 text-center text-slate-400">
                      {loading ? 'Đang tải...' : 'Không có điểm nguy hiểm nào phù hợp.'}
                    </td>
                  </tr>
                ) : (
                  hazards.map(h => (
                    <tr
                      key={h.id}
                      onClick={() => {
                        setPinMode(false);
                        setSelectedHazard(h);
                        mapRef.current?.flyTo({ center: [h.longitude, h.latitude], zoom: 12 });
                      }}
                      className={`cursor-pointer transition hover:bg-slate-50 ${
                        selectedHazard?.id === h.id ? 'bg-teal-50/70' : ''
                      }`}
                    >
                      <td className="px-4 py-3">
                        <div className="font-semibold text-slate-900">{h.title}</div>
                        <div className="text-xs text-slate-500">
                          {KIND_LABELS[h.kind] ?? h.kind} • Bán kính {h.radiusMetres}m
                        </div>
                      </td>
                      <td className="px-4 py-3 text-xs text-slate-700">{h.province || 'Chưa xác định tỉnh'}</td>
                      <td className="px-4 py-3">
                        <StatusBadge
                          label={SEVERITY_LABELS[h.severity] ?? h.severity}
                          tone={h.severity === 'danger' ? 'red' : h.severity === 'severe' ? 'amber' : 'teal'}
                        />
                      </td>
                      <td className="px-4 py-3">
                        <StatusBadge label={h.active ? 'Đang cảnh báo' : 'Đã tắt'} tone={h.active ? 'emerald' : 'slate'} />
                      </td>
                      <td className="whitespace-nowrap px-4 py-3 text-xs text-slate-500">{formatDateTime(h.updatedAt)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>

        <PaginationBar
          currentPage={cursorStack.length}
          currentCount={hazards.length}
          totalCount={total}
          hasPrevious={cursorStack.length > 1}
          hasNext={nextCursor !== null}
          loading={loading}
          onPrevious={() => {
            const prev = cursorStack.slice(0, -1);
            void loadData(prev[prev.length - 1], prev);
          }}
          onNext={() => {
            if (!nextCursor) return;
            void loadData(nextCursor, [...cursorStack, nextCursor]);
          }}
        />
      </div>
    </div>
  );
}
