"use client";

import { useEffect, useMemo, useState } from "react";
import { useVeri } from "@/lib/api";
import { para } from "@/lib/bicim";
import { Alan, Cubuk, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

const AYLAR = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"];

export default function RaporlarSayfasi() {
  const yillar = useVeri("/api/raporlar/ciro/yillar");
  const [yil, setYil] = useState<string>("");
  useEffect(() => {
    if (!yil && yillar.veri?.length) setYil(String(yillar.veri[0].Yil));
  }, [yil, yillar.veri]);

  const ciro = useVeri(yil ? `/api/raporlar/ciro?yil=${yil}` : null);
  const haftalik = useVeri("/api/raporlar/haftalik");
  const hasar = useVeri("/api/raporlar/hasar");

  const subeToplam = useMemo(() => {
    const m = new Map<string, number>();
    for (const s of ciro.veri ?? []) m.set(String(s.SubeAdi), (m.get(String(s.SubeAdi)) ?? 0) + Number(s.ToplamCiro));
    return [...m.entries()].sort((a, b) => b[1] - a[1]);
  }, [ciro.veri]);

  const aylik = useMemo(() => {
    const t = Array<number>(12).fill(0);
    for (const s of ciro.veri ?? []) t[Number(s.Ay) - 1] += Number(s.ToplamCiro);
    return t;
  }, [ciro.veri]);

  const maxSube = subeToplam[0]?.[1] ?? 0;
  const maxAy = Math.max(...aylik, 0);
  const haftalar = haftalik.veri ?? [];
  const maxHafta = Math.max(...haftalar.map((h) => Number(h.HaftalikCiro)), 0);

  return (
    <>
      <SayfaBasligi
        baslik="Raporlar"
        aciklama="Şube cirosu, sözleşme her değiştiğinde SQL Server tarafından otomatik güncellenen Indexed View'dan okunur (SUM'lar yeniden hesaplanmaz). Haftalık trend DATE_BUCKET, aylık hasar maliyeti DATETRUNC ile gruplanır."
        nesneler={["kiralama.vSubeCiroOzeti (SCHEMABINDING + COUNT_BIG + UNIQUE CLUSTERED INDEX)", "WITH (NOEXPAND)", "DATE_BUCKET(WEEK, ...)", "DATETRUNC(MONTH, ...)"]}
      />

      <Kart
        baslik="Şube cirosu — Indexed View"
        sag={
          <div className="w-32">
            <Alan etiket="Yıl">
              <Secim value={yil} onChange={(e) => setYil(e.target.value)}>
                {(yillar.veri ?? []).map((y) => (
                  <option key={String(y.Yil)}>{String(y.Yil)}</option>
                ))}
              </Secim>
            </Alan>
          </div>
        }
      >
        <HataKutusu hata={ciro.hata ?? yillar.hata} />
        <Yukleniyor aktif={ciro.yukleniyor} />
        <div className="grid gap-8 lg:grid-cols-2">
          <div>
            <h3 className="mb-3 text-xs font-medium text-slate-600">Şubelere göre toplam ciro ({yil})</h3>
            <div className="space-y-2">
              {subeToplam.map(([sube, toplam]) => (
                <Cubuk key={sube} etiket={sube} deger={toplam} max={maxSube} metin={para(toplam)} />
              ))}
            </div>
          </div>
          <div>
            <h3 className="mb-3 text-xs font-medium text-slate-600">Aylara göre toplam ciro ({yil})</h3>
            <div className="flex h-48 items-end gap-1.5">
              {aylik.map((t, i) => (
                <div key={i} className="flex flex-1 flex-col items-center gap-1">
                  <div
                    className="w-full rounded-t bg-teal-600"
                    style={{ height: `${maxAy ? Math.max(1, (t / maxAy) * 100) : 0}%` }}
                    title={para(t)}
                  />
                  <span className="text-[10px] text-slate-500">{AYLAR[i]}</span>
                </div>
              ))}
            </div>
          </div>
        </div>
        <details className="mt-6">
          <summary className="cursor-pointer text-xs text-slate-600">View satırlarını göster ({ciro.veri?.length ?? 0})</summary>
          <div className="mt-2">
            <Tablo satirlar={ciro.veri} />
          </div>
        </details>
        <SqlKutusu sonuc={ciro.sonuc} />
      </Kart>

      <div className="mt-6 grid gap-6 xl:grid-cols-2">
        <Kart baslik="Haftalık kiralama trendi — DATE_BUCKET" aciklama="Son 26 hafta, tüm şubeler">
          <HataKutusu hata={haftalik.hata} />
          <div className="flex h-40 items-end gap-0.5">
            {haftalar.map((h) => (
              <div
                key={String(h.HaftaBaslangici)}
                className="flex-1 rounded-t bg-sky-600/80"
                style={{ height: `${maxHafta ? Math.max(1, (Number(h.HaftalikCiro) / maxHafta) * 100) : 0}%` }}
                title={`${new Date(String(h.HaftaBaslangici)).toLocaleDateString("tr-TR")}: ${para(h.HaftalikCiro)} · ${String(h.SozlesmeSayisi)} sözleşme`}
              />
            ))}
          </div>
          <details className="mt-4">
            <summary className="cursor-pointer text-xs text-slate-600">Tabloyu göster</summary>
            <div className="mt-2">
              <Tablo satirlar={haftalar} />
            </div>
          </details>
          <SqlKutusu sonuc={haftalik.sonuc} />
        </Kart>

        <Kart baslik="Aylık hasar maliyeti — DATETRUNC" aciklama="Son 12 ay">
          <HataKutusu hata={hasar.hata} />
          <Tablo satirlar={hasar.veri} />
          <SqlKutusu sonuc={hasar.sonuc} />
        </Kart>
      </div>
    </>
  );
}
