"use client";

import { useEffect, useMemo, useState } from "react";
import { useVeri } from "@/lib/api";
import { para } from "@/lib/bicim";
import { Alan, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";
import { AlanGrafik, CubukGrafik } from "@/components/grafik";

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

  const haftalar = haftalik.veri ?? [];
  const subeVeri = subeToplam.map(([Sube, Ciro]) => ({ Sube, Ciro }));
  const ayVeri = aylik.map((Ciro, i) => ({ Ay: AYLAR[i], Ciro }));
  const haftaVeri = haftalar.map((h) => ({
    Hafta: new Date(String(h.HaftaBaslangici)).toLocaleDateString("tr-TR", { day: "2-digit", month: "short" }),
    Ciro: Number(h.HaftalikCiro),
  }));
  const hasarVeri = [...(hasar.veri ?? [])].reverse().map((h) => {
    const d = new Date(String(h.Ay));
    return {
      Ay: `${AYLAR[d.getMonth()]} ${String(d.getFullYear()).slice(2)}`,
      Sigorta: Number(h.SigortaKarsilanan ?? 0),
      Musteri: Number(h.MusteriyeYansiyan ?? 0),
      Sirket: Number(h.SirketeKalan ?? 0),
    };
  });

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
            <h3 className="mb-2 text-xs font-medium text-slate-500">Şubelere göre toplam ciro ({yil})</h3>
            <CubukGrafik
              veri={subeVeri}
              x="Sube"
              seriler={[{ anahtar: "Ciro", ad: "Ciro", renkSirasi: 0 }]}
              bicim={para}
              yatay
              yukseklik={Math.max(240, subeVeri.length * 30)}
              etiketGenisligi={140}
            />
          </div>
          <div>
            <h3 className="mb-2 text-xs font-medium text-slate-500">Aylara göre toplam ciro ({yil})</h3>
            <CubukGrafik veri={ayVeri} x="Ay" seriler={[{ anahtar: "Ciro", ad: "Ciro", renkSirasi: 0 }]} bicim={para} yukseklik={260} />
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
          <AlanGrafik veri={haftaVeri} x="Hafta" y="Ciro" ad="Haftalık ciro" bicim={para} yukseklik={240} />
          <details className="mt-4">
            <summary className="cursor-pointer text-xs text-slate-600">Tabloyu göster</summary>
            <div className="mt-2">
              <Tablo satirlar={haftalar} />
            </div>
          </details>
          <SqlKutusu sonuc={haftalik.sonuc} />
        </Kart>

        <Kart baslik="Aylık hasar maliyeti — DATETRUNC" aciklama="Son 12 ay · sütun yüksekliği = toplam maliyet; maliyeti kim üstlendi?">
          <HataKutusu hata={hasar.hata} />
          <CubukGrafik
            veri={hasarVeri}
            x="Ay"
            seriler={[
              { anahtar: "Sigorta", ad: "Sigorta", renkSirasi: 0 },
              { anahtar: "Musteri", ad: "Müşteri", renkSirasi: 1 },
              { anahtar: "Sirket", ad: "Şirkete kalan", renkSirasi: 2 },
            ]}
            bicim={para}
            yigin
            yukseklik={240}
          />
          <details className="mt-4">
            <summary className="cursor-pointer text-xs text-slate-600">Tabloyu göster</summary>
            <div className="mt-2">
              <Tablo satirlar={hasar.veri} />
            </div>
          </details>
          <SqlKutusu sonuc={hasar.sonuc} />
        </Kart>
      </div>
    </>
  );
}
