"use client";

import { useVeri, type Satir } from "@/lib/api";
import { bicimle, para } from "@/lib/bicim";
import { Buton, Cubuk, Gosterge, HataKutusu, Kart, SayfaBasligi, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

type Panel = { aracDurum: Satir[]; ozet: Satir | null; sonIslemler: Satir[]; nesneler: Satir[] };

export default function PanelSayfasi() {
  const { sonuc, veri, hata, yukleniyor, yenile } = useVeri<Panel>("/api/dashboard");
  const o = veri?.ozet ?? {};
  const toplamArac = (veri?.aracDurum ?? []).reduce((t, s) => t + Number(s.Adet ?? 0), 0);

  return (
    <>
      <SayfaBasligi
        baslik="Panel"
        aciklama="Filo ve kiralama durumunun özeti. Bu ayın cirosu, Indexed View (kiralama.vSubeCiroOzeti) üzerinden NOEXPAND ipucuyla, toplamlar yeniden hesaplanmadan okunur."
        nesneler={["kiralama.vSubeCiroOzeti WITH (NOEXPAND)", "denetim.IslemLog", "sys.objects"]}
      />

      <div className="mb-4 flex justify-end">
        <Buton tur="ikincil" onClick={() => void yenile()} disabled={yukleniyor}>
          Yenile
        </Buton>
      </div>
      <HataKutusu hata={hata} />
      <Yukleniyor aktif={yukleniyor && !veri} />

      <div className="grid grid-cols-2 gap-3 md:grid-cols-4 xl:grid-cols-7">
        <Gosterge etiket="Aktif sözleşme" deger={bicimle(o.AktifSozlesme)} />
        <Gosterge etiket="Gecikmiş iade" deger={bicimle(o.GecikmisIade)} vurgu={Number(o.GecikmisIade) > 0} />
        <Gosterge etiket="Gelecek rezervasyon" deger={bicimle(o.GelecekRezervasyon)} />
        <Gosterge etiket="Açık hasar dosyası" deger={bicimle(o.AcikHasar)} />
        <Gosterge etiket="Bu ayın cirosu" deger={para(o.BuAyCiro)} ipucu="Indexed View" />
        <Gosterge etiket="Müşteri" deger={bicimle(o.MusteriSayisi)} />
        <Gosterge etiket="Araç" deger={bicimle(o.AracSayisi)} />
      </div>

      <div className="mt-6 grid gap-6 xl:grid-cols-2">
        <Kart baslik="Araç durum dağılımı" aciklama="filo.Arac.Durum">
          <div className="space-y-2.5">
            {(veri?.aracDurum ?? []).map((s) => (
              <Cubuk
                key={String(s.Durum)}
                etiket={String(s.Durum)}
                deger={Number(s.Adet)}
                max={toplamArac}
                metin={`${s.Adet} (${toplamArac ? Math.round((Number(s.Adet) / toplamArac) * 100) : 0}%)`}
              />
            ))}
          </div>
        </Kart>

        <Kart baslik="Veritabanı nesneleri" aciklama="5 şema: filo, kiralama, fiyatlandirma, hasar, denetim">
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
            {(veri?.nesneler ?? []).map((s) => (
              <div key={String(s.NesneTuru)} className="rounded-lg bg-slate-50 px-3 py-2">
                <div className="text-[11px] text-slate-500">{String(s.NesneTuru)}</div>
                <div className="text-lg font-semibold tabular-nums">{bicimle(s.Adet)}</div>
              </div>
            ))}
          </div>
        </Kart>
      </div>

      <Kart className="mt-6" baslik="Son işlemler" aciklama="denetim.IslemLog — prosedürler ve trigger tarafından yazılır">
        <Tablo satirlar={veri?.sonIslemler} />
      </Kart>

      <SqlKutusu sonuc={sonuc} />
    </>
  );
}
