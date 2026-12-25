"use client";

import type { ReactNode } from "react";
import {
  Area,
  AreaChart,
  Bar,
  BarChart,
  CartesianGrid,
  Cell,
  Legend,
  Pie,
  PieChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";
import { useTema } from "@/lib/tema";

/*
 * Grafik renkleri: doğrulanmış kategorik palet (renk körlüğüne uygun sıra).
 * Koyu tema kendi tonlarını kullanır (otomatik ters çevirme değil).
 * Renk sıralamaya göre değil varlığa göre atanır: aynı kategori her zaman aynı rengi alır.
 */
const PALET = {
  acik: ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"],
  koyu: ["#338ced", "#e76624", "#00a888", "#d28e05", "#e24d8b", "#0aac23", "#9887ef", "#eb6263"],
};

export function useGrafikRenk() {
  const { tema } = useTema();
  const koyu = tema === "koyu";
  return {
    seri: koyu ? PALET.koyu : PALET.acik,
    izgara: koyu ? "#1e293b" : "#e2e8f0",
    eksen: koyu ? "#94a3b8" : "#64748b",
    yuzey: koyu ? "#0f172a" : "#ffffff",
    imlec: koyu ? "rgba(148,163,184,0.10)" : "rgba(100,116,139,0.08)",
  };
}

const kisaSayi = new Intl.NumberFormat("tr-TR", { notation: "compact", maximumFractionDigits: 1 });
export const kisaBicim = (d: number) => kisaSayi.format(d);

/* ---------------------------------------------------------------- İpucu kutusu */
type IpucuSatiri = { name?: string | number; value?: number | string; color?: string; payload?: Record<string, unknown> };

function Ipucu({
  active,
  payload,
  label,
  bicim,
  baslikBicim,
  toplamGoster,
}: {
  active?: boolean;
  payload?: IpucuSatiri[];
  label?: string | number;
  bicim: (d: number) => string;
  baslikBicim?: (l: string) => string;
  /** Yığılmış grafikte parçaların toplamını da göster */
  toplamGoster?: boolean;
}) {
  if (!active || !payload?.length) return null;
  const baslik = label !== undefined ? String(label) : String(payload[0].name ?? "");
  return (
    <div className="rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs shadow-lg">
      <div className="mb-1 font-medium text-slate-900">{baslikBicim ? baslikBicim(baslik) : baslik}</div>
      {payload.map((p, i) => (
        <div key={i} className="flex items-center gap-2 text-slate-600">
          <span className="h-2 w-2 rounded-full" style={{ background: p.color ?? (p.payload?.fill as string) }} />
          <span>{p.name}</span>
          <span className="ml-auto pl-3 font-medium tabular-nums text-slate-900">{bicim(Number(p.value))}</span>
        </div>
      ))}
      {toplamGoster && payload.length > 1 && (
        <div className="mt-1 flex items-center gap-2 border-t border-slate-200 pt-1 font-medium text-slate-900">
          <span>Toplam</span>
          <span className="ml-auto pl-3 tabular-nums">{bicim(payload.reduce((t, p) => t + Number(p.value ?? 0), 0))}</span>
        </div>
      )}
    </div>
  );
}

function Lejant({ payload }: { payload?: { value: string; color: string }[] }) {
  return (
    <div className="flex flex-wrap justify-center gap-x-4 gap-y-1 pt-2 text-xs text-slate-600">
      {payload?.map((p) => (
        <span key={p.value} className="inline-flex items-center gap-1.5">
          <span className="h-2.5 w-2.5 rounded-sm" style={{ background: p.color }} />
          {p.value}
        </span>
      ))}
    </div>
  );
}

function Bos({ yukseklik }: { yukseklik: number }) {
  return (
    <div className="flex items-center justify-center text-sm text-slate-400" style={{ height: yukseklik }}>
      Gösterilecek veri yok.
    </div>
  );
}

/* ---------------------------------------------------------------- Alan grafiği (zaman serisi) */
export function AlanGrafik<T extends Record<string, unknown>>({
  veri,
  x,
  y,
  ad,
  bicim,
  yukseklik = 260,
  renkSirasi = 0,
}: {
  veri: T[];
  x: keyof T & string;
  y: keyof T & string;
  ad: string;
  bicim: (d: number) => string;
  yukseklik?: number;
  renkSirasi?: number;
}) {
  const r = useGrafikRenk();
  if (!veri.length) return <Bos yukseklik={yukseklik} />;
  const renk = r.seri[renkSirasi];
  const kimlik = `alan-${String(y)}-${renkSirasi}`;
  return (
    <ResponsiveContainer width="100%" height={yukseklik}>
      <AreaChart data={veri} margin={{ top: 8, right: 8, bottom: 0, left: 0 }}>
        <defs>
          <linearGradient id={kimlik} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor={renk} stopOpacity={0.25} />
            <stop offset="100%" stopColor={renk} stopOpacity={0} />
          </linearGradient>
        </defs>
        <CartesianGrid vertical={false} stroke={r.izgara} />
        <XAxis dataKey={x} tick={{ fill: r.eksen, fontSize: 11 }} axisLine={false} tickLine={false} minTickGap={16} />
        <YAxis tickFormatter={kisaBicim} tick={{ fill: r.eksen, fontSize: 11 }} axisLine={false} tickLine={false} width={48} />
        <Tooltip
          cursor={{ stroke: r.eksen, strokeDasharray: "3 3" }}
          content={(p) => <Ipucu {...(p as object)} bicim={bicim} />}
        />
        <Area
          type="monotone"
          dataKey={y}
          name={ad}
          stroke={renk}
          strokeWidth={2}
          fill={`url(#${kimlik})`}
          dot={false}
          activeDot={{ r: 5, strokeWidth: 2, stroke: r.yuzey }}
        />
      </AreaChart>
    </ResponsiveContainer>
  );
}

/* ---------------------------------------------------------------- Çubuk grafik (tek veya yığılmış seri) */
export function CubukGrafik<T extends Record<string, unknown>>({
  veri,
  x,
  seriler,
  bicim,
  yatay = false,
  yigin = false,
  yukseklik = 260,
  etiketGenisligi = 120,
}: {
  veri: T[];
  x: keyof T & string;
  seriler: { anahtar: keyof T & string; ad: string; renkSirasi: number }[];
  bicim: (d: number) => string;
  yatay?: boolean;
  yigin?: boolean;
  yukseklik?: number;
  etiketGenisligi?: number;
}) {
  const r = useGrafikRenk();
  if (!veri.length) return <Bos yukseklik={yukseklik} />;
  const cokSeri = seriler.length > 1;
  return (
    <ResponsiveContainer width="100%" height={yukseklik}>
      <BarChart
        data={veri}
        layout={yatay ? "vertical" : "horizontal"}
        margin={{ top: 8, right: 12, bottom: 0, left: 0 }}
        barCategoryGap={yatay ? 6 : "22%"}
      >
        <CartesianGrid vertical={yatay} horizontal={!yatay} stroke={r.izgara} />
        {yatay ? (
          <>
            <XAxis type="number" tickFormatter={kisaBicim} tick={{ fill: r.eksen, fontSize: 11 }} axisLine={false} tickLine={false} />
            <YAxis
              type="category"
              dataKey={x}
              width={etiketGenisligi}
              tick={{ fill: r.eksen, fontSize: 11 }}
              axisLine={false}
              tickLine={false}
              interval={0}
            />
          </>
        ) : (
          <>
            <XAxis dataKey={x} tick={{ fill: r.eksen, fontSize: 11 }} axisLine={false} tickLine={false} interval="preserveStartEnd" />
            <YAxis tickFormatter={kisaBicim} tick={{ fill: r.eksen, fontSize: 11 }} axisLine={false} tickLine={false} width={48} />
          </>
        )}
        <Tooltip cursor={{ fill: r.imlec }} content={(p) => <Ipucu {...(p as object)} bicim={bicim} toplamGoster={yigin} />} />
        {cokSeri && <Legend content={(p) => <Lejant payload={p.payload as { value: string; color: string }[]} />} />}
        {seriler.map((s, i) => {
          const sonYigin = !yigin || i === seriler.length - 1;
          const yaricap: [number, number, number, number] = sonYigin ? (yatay ? [0, 4, 4, 0] : [4, 4, 0, 0]) : [0, 0, 0, 0];
          return (
            <Bar
              key={s.anahtar}
              dataKey={s.anahtar}
              name={s.ad}
              fill={r.seri[s.renkSirasi]}
              stackId={yigin ? "y" : undefined}
              radius={yaricap}
              stroke={yigin ? r.yuzey : undefined}
              strokeWidth={yigin ? 1 : 0}
              maxBarSize={yatay ? 18 : 36}
            />
          );
        })}
      </BarChart>
    </ResponsiveContainer>
  );
}

/* ---------------------------------------------------------------- Halka grafik (parça-bütün) */
export function HalkaGrafik({
  veri,
  bicim,
  renkSirasi,
  merkez,
  yukseklik = 240,
}: {
  veri: { ad: string; deger: number }[];
  bicim: (d: number) => string;
  /** Kategori adı -> palet sırası (renk varlığa sabitlenir) */
  renkSirasi: (ad: string, i: number) => number;
  merkez?: ReactNode;
  yukseklik?: number;
}) {
  const r = useGrafikRenk();
  if (!veri.length) return <Bos yukseklik={yukseklik} />;
  const toplam = veri.reduce((t, v) => t + v.deger, 0);
  return (
    <div className="grid items-center gap-4 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
      <div className="relative" style={{ height: yukseklik }}>
        <ResponsiveContainer width="100%" height="100%">
          <PieChart>
            <Tooltip content={(p) => <Ipucu {...(p as object)} bicim={bicim} />} />
            <Pie
              data={veri}
              dataKey="deger"
              nameKey="ad"
              innerRadius="62%"
              outerRadius="92%"
              paddingAngle={1.5}
              stroke={r.yuzey}
              strokeWidth={2}
              isAnimationActive={false}
            >
              {veri.map((v, i) => (
                <Cell key={v.ad} fill={r.seri[renkSirasi(v.ad, i)]} />
              ))}
            </Pie>
          </PieChart>
        </ResponsiveContainer>
        {merkez && <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center">{merkez}</div>}
      </div>
      <ul className="space-y-2 text-sm">
        {veri.map((v, i) => (
          <li key={v.ad} className="flex items-center gap-2">
            <span className="h-2.5 w-2.5 shrink-0 rounded-sm" style={{ background: r.seri[renkSirasi(v.ad, i)] }} />
            <span className="min-w-0 truncate text-slate-600" title={v.ad}>{v.ad}</span>
            <span className="ml-auto whitespace-nowrap font-medium tabular-nums text-slate-900">{bicim(v.deger)}</span>
            <span className="w-10 text-right text-xs tabular-nums text-slate-400">
              {toplam ? Math.round((v.deger / toplam) * 100) : 0}%
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}
