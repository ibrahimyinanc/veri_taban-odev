"use client";

import type { ReactNode, SelectHTMLAttributes, InputHTMLAttributes, ButtonHTMLAttributes } from "react";
import type { Satir } from "@/lib/api";
import { baslikYap, bicimle } from "@/lib/bicim";

/* ---------------------------------------------------------------- Kart */
export function Kart({
  baslik,
  aciklama,
  sag,
  children,
  className = "",
}: {
  baslik?: ReactNode;
  aciklama?: ReactNode;
  sag?: ReactNode;
  children: ReactNode;
  className?: string;
}) {
  return (
    <section className={`rounded-xl border border-slate-200 bg-white shadow-sm ${className}`}>
      {(baslik || sag) && (
        <header className="flex flex-wrap items-start justify-between gap-3 border-b border-slate-100 px-5 py-3">
          <div>
            <h2 className="text-sm font-semibold text-slate-800">{baslik}</h2>
            {aciklama && <p className="mt-0.5 text-xs text-slate-500">{aciklama}</p>}
          </div>
          {sag}
        </header>
      )}
      <div className="p-5">{children}</div>
    </section>
  );
}

/* ---------------------------------------------------------------- Sayfa başlığı */
export function SayfaBasligi({ baslik, aciklama, nesneler }: { baslik: string; aciklama: string; nesneler: string[] }) {
  return (
    <div className="mb-6">
      <h1 className="text-xl font-semibold text-slate-900">{baslik}</h1>
      <p className="mt-1 max-w-3xl text-sm text-slate-600">{aciklama}</p>
      <div className="mt-3 flex flex-wrap gap-1.5">
        {nesneler.map((n) => (
          <code key={n} className="rounded bg-slate-100 px-2 py-0.5 text-xs text-slate-700">
            {n}
          </code>
        ))}
      </div>
    </div>
  );
}

/* ---------------------------------------------------------------- Çalışan SQL */
export function SqlKutusu({
  sonuc,
  acik = false,
}: {
  sonuc?: { sql: string; parametreler?: unknown; sureMs: number } | null;
  acik?: boolean;
}) {
  if (!sonuc) return null;
  return (
    <details open={acik} className="mt-4 overflow-hidden rounded-lg border border-slate-800 bg-slate-950 text-slate-100">
      <summary className="flex cursor-pointer select-none items-center justify-between px-4 py-2 text-xs text-slate-300">
        <span>Çalışan T-SQL</span>
        <span className="tabular-nums text-slate-400">{sonuc.sureMs} ms</span>
      </summary>
      <pre className="overflow-x-auto px-4 pb-4 text-[12px] leading-relaxed">
        <code>{sonuc.sql.trim()}</code>
      </pre>
      {sonuc.parametreler ? (
        <pre className="overflow-x-auto border-t border-slate-800 px-4 py-3 text-[12px] text-emerald-300">
          {"-- Parametreler\n" + JSON.stringify(sonuc.parametreler, null, 2)}
        </pre>
      ) : null}
    </details>
  );
}

/* ---------------------------------------------------------------- Tablo */
export function Tablo({
  satirlar,
  sutunlar,
  bos = "Kayıt yok.",
  satirSonu,
  satirSinifi,
  yukseklik = "max-h-[28rem]",
}: {
  satirlar?: Satir[] | null;
  sutunlar?: string[];
  bos?: string;
  satirSonu?: (s: Satir) => ReactNode;
  satirSinifi?: (s: Satir) => string;
  yukseklik?: string;
}) {
  if (!satirlar || satirlar.length === 0) return <p className="py-6 text-center text-sm text-slate-500">{bos}</p>;
  const anahtarlar = sutunlar ?? Object.keys(satirlar[0]);
  return (
    <div className={`overflow-auto rounded-lg border border-slate-200 ${yukseklik}`}>
      <table className="min-w-full text-left text-xs">
        <thead className="sticky top-0 z-10 bg-slate-50 text-slate-600">
          <tr>
            {anahtarlar.map((k) => (
              <th key={k} className="whitespace-nowrap px-3 py-2 font-medium">
                {baslikYap(k)}
              </th>
            ))}
            {satirSonu && <th className="px-3 py-2" />}
          </tr>
        </thead>
        <tbody className="divide-y divide-slate-100">
          {satirlar.map((s, i) => (
            <tr key={i} className={`hover:bg-slate-50 ${satirSinifi?.(s) ?? ""}`}>
              {anahtarlar.map((k) => (
                <td key={k} className="max-w-[22rem] truncate whitespace-nowrap px-3 py-1.5 text-slate-800" title={bicimle(s[k], k)}>
                  {k === "Durum" || k === "AracDurumu" || k === "MevcutDurum" ? <DurumRozeti durum={String(s[k] ?? "")} /> : bicimle(s[k], k)}
                </td>
              ))}
              {satirSonu && <td className="whitespace-nowrap px-3 py-1.5 text-right">{satirSonu(s)}</td>}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/* ---------------------------------------------------------------- Durum rozeti */
const DURUM_RENK: Record<string, string> = {
  "Müsait": "bg-emerald-50 text-emerald-700 ring-emerald-600/20",
  "Kirada": "bg-sky-50 text-sky-700 ring-sky-600/20",
  "Rezerve": "bg-violet-50 text-violet-700 ring-violet-600/20",
  "Bakımda": "bg-amber-50 text-amber-800 ring-amber-600/20",
  "Transferde": "bg-indigo-50 text-indigo-700 ring-indigo-600/20",
  "Hizmet Dışı": "bg-rose-50 text-rose-700 ring-rose-600/20",
  "Aktif": "bg-sky-50 text-sky-700 ring-sky-600/20",
  "Gecikmede": "bg-rose-50 text-rose-700 ring-rose-600/20",
  "Tamamlandı": "bg-emerald-50 text-emerald-700 ring-emerald-600/20",
  "Başarılı": "bg-emerald-50 text-emerald-700 ring-emerald-600/20",
  "Başarısız": "bg-rose-50 text-rose-700 ring-rose-600/20",
  "Kapandı": "bg-emerald-50 text-emerald-700 ring-emerald-600/20",
  "Açık": "bg-amber-50 text-amber-800 ring-amber-600/20",
  "Onarımda": "bg-amber-50 text-amber-800 ring-amber-600/20",
  "Planlandı": "bg-slate-100 text-slate-700 ring-slate-500/20",
  "Devam Ediyor": "bg-amber-50 text-amber-800 ring-amber-600/20",
};

export function DurumRozeti({ durum }: { durum: string }) {
  if (!durum) return <span className="text-slate-400">—</span>;
  const renk = DURUM_RENK[durum] ?? "bg-slate-100 text-slate-700 ring-slate-500/20";
  return <span className={`inline-flex items-center rounded-md px-1.5 py-0.5 text-[11px] font-medium ring-1 ring-inset ${renk}`}>{durum}</span>;
}

/* ---------------------------------------------------------------- Gösterge */
export function Gosterge({ etiket, deger, ipucu, vurgu }: { etiket: string; deger: ReactNode; ipucu?: string; vurgu?: boolean }) {
  return (
    <div className="rounded-xl border border-slate-200 bg-white px-4 py-3 shadow-sm">
      <div className="text-xs text-slate-500">{etiket}</div>
      <div className={`mt-1 text-xl font-semibold tabular-nums ${vurgu ? "text-rose-600" : "text-slate-900"}`}>{deger}</div>
      {ipucu && <div className="mt-0.5 text-[11px] text-slate-400">{ipucu}</div>}
    </div>
  );
}

/* ---------------------------------------------------------------- Uyarılar */
export function HataKutusu({ hata }: { hata?: string | null }) {
  if (!hata) return null;
  return <div className="mt-3 rounded-lg border border-rose-200 bg-rose-50 px-4 py-3 text-sm text-rose-800">{hata}</div>;
}

export function BilgiKutusu({ children, tur = "bilgi" }: { children: ReactNode; tur?: "bilgi" | "basari" | "uyari" }) {
  const renk =
    tur === "basari"
      ? "border-emerald-200 bg-emerald-50 text-emerald-900"
      : tur === "uyari"
        ? "border-amber-200 bg-amber-50 text-amber-900"
        : "border-slate-200 bg-slate-50 text-slate-700";
  return <div className={`rounded-lg border px-4 py-3 text-sm ${renk}`}>{children}</div>;
}

export function Yukleniyor({ aktif }: { aktif: boolean }) {
  if (!aktif) return null;
  return <p className="py-2 text-xs text-slate-500">Yükleniyor…</p>;
}

/* ---------------------------------------------------------------- Form öğeleri */
export function Alan({ etiket, children, aciklama }: { etiket: string; children: ReactNode; aciklama?: string }) {
  return (
    <label className="block">
      <span className="mb-1 block text-xs font-medium text-slate-600">{etiket}</span>
      {children}
      {aciklama && <span className="mt-1 block text-[11px] text-slate-400">{aciklama}</span>}
    </label>
  );
}

const girdiSinifi =
  "w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 shadow-sm focus:border-teal-600 focus:outline-none focus:ring-1 focus:ring-teal-600 disabled:bg-slate-100";

export function Girdi(props: InputHTMLAttributes<HTMLInputElement>) {
  return <input {...props} className={`${girdiSinifi} ${props.className ?? ""}`} />;
}

export function Secim(props: SelectHTMLAttributes<HTMLSelectElement>) {
  return <select {...props} className={`${girdiSinifi} ${props.className ?? ""}`} />;
}

export function Buton({
  tur = "ana",
  className = "",
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { tur?: "ana" | "ikincil" | "tehlike" }) {
  const renk =
    tur === "ana"
      ? "bg-teal-700 text-white hover:bg-teal-800"
      : tur === "tehlike"
        ? "bg-rose-600 text-white hover:bg-rose-700"
        : "bg-white text-slate-700 ring-1 ring-inset ring-slate-300 hover:bg-slate-50";
  return (
    <button
      {...props}
      className={`inline-flex items-center justify-center gap-1.5 rounded-md px-3 py-1.5 text-sm font-medium shadow-sm transition disabled:cursor-not-allowed disabled:opacity-50 ${renk} ${className}`}
    />
  );
}

/* ---------------------------------------------------------------- Yatay çubuk grafik */
export function Cubuk({ etiket, deger, max, metin }: { etiket: string; deger: number; max: number; metin: string }) {
  const oran = max > 0 ? Math.max(2, (deger / max) * 100) : 0;
  return (
    <div className="grid grid-cols-[10rem_1fr_7rem] items-center gap-3 text-xs">
      <span className="truncate text-slate-600" title={etiket}>
        {etiket}
      </span>
      <div className="h-2.5 rounded-full bg-slate-100">
        <div className="h-2.5 rounded-full bg-teal-600" style={{ width: `${oran}%` }} />
      </div>
      <span className="text-right tabular-nums text-slate-700">{metin}</span>
    </div>
  );
}

/* ---------------------------------------------------------------- Sekmeler */
export function Sekmeler<T extends string>({
  secili,
  sekmeler,
  degistir,
}: {
  secili: T;
  sekmeler: { anahtar: T; etiket: string }[];
  degistir: (t: T) => void;
}) {
  return (
    <div className="mb-4 flex gap-1 border-b border-slate-200">
      {sekmeler.map((s) => (
        <button
          key={s.anahtar}
          onClick={() => degistir(s.anahtar)}
          className={`-mb-px border-b-2 px-3 py-2 text-sm ${
            secili === s.anahtar ? "border-teal-700 font-medium text-teal-800" : "border-transparent text-slate-500 hover:text-slate-800"
          }`}
        >
          {s.etiket}
        </button>
      ))}
    </div>
  );
}
