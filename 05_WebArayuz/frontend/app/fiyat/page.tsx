"use client";

import { useState } from "react";
import { api, gonder, sorguDizesi, useIslem, useVeri, type Satir } from "@/lib/api";
import { bicimle, gunEkle, para, yerelGirdi } from "@/lib/bicim";
import { Alan, Buton, Girdi, Gosterge, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu } from "@/components/ui";

type FiyatSonuc = { ciktilar: Satir; detay: Satir | null };
type CarpanSonuc = { carpan: Satir | null; bilgi: Satir | null };

export default function FiyatSayfasi() {
  const subeler = useVeri("/api/subeler");
  const kategoriler = useVeri("/api/kategoriler");
  const kuponlar = useVeri("/api/kuponlar/aktif");

  const [subeId, setSubeId] = useState("1");
  const [kategoriId, setKategoriId] = useState("1");
  const [alis, setAlis] = useState(yerelGirdi(gunEkle(30)));
  const [iade, setIade] = useState(yerelGirdi(gunEkle(34)));
  const [kupon, setKupon] = useState("");

  const prosedur = useIslem<FiyatSonuc>();
  const fonksiyon = useIslem<CarpanSonuc>();

  const hesapla = () => {
    void prosedur.calistir(() =>
      gonder<FiyatSonuc>("/api/fiyat/hesapla", {
        subeId: Number(subeId),
        kategoriId: Number(kategoriId),
        alis,
        iade,
        kuponKodu: kupon || null,
      }),
    );
    void fonksiyon.calistir(() => api<CarpanSonuc>(`/api/fiyat/carpan${sorguDizesi({ subeId, kategoriId, alis, iade })}`));
  };

  const c = prosedur.veri?.ciktilar ?? {};
  const d = prosedur.veri?.detay ?? {};

  return (
    <>
      <SayfaBasligi
        baslik="Dinamik Fiyat Hesaplama"
        aciklama="Stored procedure fiyatı sezon tarifesi, şube/kategori doluluğu, erken rezervasyon indirimi ve kuponla hesaplar. Sonucu OUTPUT parametreleriyle döndürür ve her hesabı FiyatHesaplamaLog tablosuna yazar. Aynı çarpan, inline scalar UDF ile de tek başına hesaplanır."
        nesneler={["fiyatlandirma.usp_DinamikFiyatHesapla (OUTPUT)", "fiyatlandirma.fn_DinamikFiyatCarpani (WITH INLINE = ON)", "fiyatlandirma.FiyatHesaplamaLog"]}
      />

      <Kart baslik="Parametreler">
        <div className="grid gap-3 sm:grid-cols-3 lg:grid-cols-6">
          <Alan etiket="Şube">
            <Secim value={subeId} onChange={(e) => setSubeId(e.target.value)}>
              {(subeler.veri ?? []).map((s) => (
                <option key={String(s.SubeID)} value={String(s.SubeID)}>
                  {String(s.SubeAdi)}
                </option>
              ))}
            </Secim>
          </Alan>
          <Alan etiket="Kategori">
            <Secim value={kategoriId} onChange={(e) => setKategoriId(e.target.value)}>
              {(kategoriler.veri ?? []).map((k) => (
                <option key={String(k.KategoriID)} value={String(k.KategoriID)}>
                  {String(k.KategoriAdi)} — {para(k.GunlukTabanFiyat)}
                </option>
              ))}
            </Secim>
          </Alan>
          <Alan etiket="Alış">
            <Girdi type="datetime-local" value={alis} onChange={(e) => setAlis(e.target.value)} />
          </Alan>
          <Alan etiket="İade">
            <Girdi type="datetime-local" value={iade} onChange={(e) => setIade(e.target.value)} />
          </Alan>
          <Alan etiket="Kupon (isteğe bağlı)">
            <Secim value={kupon} onChange={(e) => setKupon(e.target.value)}>
              <option value="">Kupon yok</option>
              {(kuponlar.veri ?? []).map((k) => (
                <option key={String(k.KuponKodu)} value={String(k.KuponKodu)}>
                  {String(k.KuponKodu)} — {String(k.IndirimTipi) === "Yüzde" ? `%${k.IndirimDegeri}` : para(k.IndirimDegeri)}
                </option>
              ))}
            </Secim>
          </Alan>
          <div className="flex items-end">
            <Buton className="w-full" onClick={hesapla} disabled={prosedur.calisiyor}>
              {prosedur.calisiyor ? "Hesaplanıyor…" : "Fiyatı hesapla"}
            </Buton>
          </div>
        </div>
        <HataKutusu hata={prosedur.hata} />
      </Kart>

      {prosedur.veri && (
        <>
          <div className="mt-6 grid grid-cols-2 gap-3 md:grid-cols-4">
            <Gosterge etiket="@GunSayisi OUTPUT" deger={bicimle(c.GunSayisi)} />
            <Gosterge etiket="@DinamikCarpan OUTPUT" deger={bicimle(c.DinamikCarpan)} />
            <Gosterge etiket="@HesaplananGunlukFiyat OUTPUT" deger={para(c.HesaplananGunlukFiyat)} />
            <Gosterge etiket="@ToplamFiyat OUTPUT" deger={para(c.ToplamFiyat)} ipucu={`Kupon indirimi: ${para(c.KuponIndirimTutari)}`} />
          </div>

          <div className="mt-6 grid gap-6 lg:grid-cols-2">
            <Kart baslik="Fiyatın bileşenleri" aciklama="Prosedürün döndürdüğü sonuç kümesi">
              <dl className="grid grid-cols-2 gap-x-6 gap-y-2 text-sm">
                {[
                  ["Kategori taban fiyatı", para(d.TabanGunlukFiyat)],
                  ["Araç çarpanı", bicimle(d.AracCarpani)],
                  ["Sezon çarpanı", bicimle(d.SezonCarpani)],
                  ["Doluluk oranı", `%${bicimle(d.DolulukOraniYuzde)}`],
                  ["Doluluk çarpanı", bicimle(d.DolulukCarpani)],
                  ["Erken rezervasyon indirimi", `%${bicimle(d.ErkenRezervasyonIndirimYuzde)}`],
                  ["Dinamik çarpan", bicimle(d.DinamikCarpan)],
                  ["Ara toplam", para(d.AraToplam)],
                  ["Kupon indirimi", para(d.KuponIndirimi)],
                  ["Toplam", para(d.ToplamFiyat)],
                  ["Log kaydı (FiyatLogID)", bicimle(d.FiyatLogID, "FiyatLogID")],
                ].map(([e, v]) => (
                  <div key={e} className="flex justify-between border-b border-slate-100 py-1">
                    <dt className="text-slate-500">{e}</dt>
                    <dd className="font-medium tabular-nums">{v}</dd>
                  </div>
                ))}
              </dl>
              <SqlKutusu sonuc={prosedur.sonuc} />
            </Kart>

            <Kart baslik="Scalar UDF ile aynı çarpan" aciklama="SELECT fiyatlandirma.fn_DinamikFiyatCarpani(...)">
              <HataKutusu hata={fonksiyon.hata} />
              <div className="grid grid-cols-2 gap-3">
                <Gosterge etiket="UDF sonucu" deger={bicimle(fonksiyon.veri?.carpan?.DinamikCarpan)} />
                <Gosterge
                  etiket="is_inlineable"
                  deger={fonksiyon.veri?.bilgi?.InlineEdilebilir ? "Evet (Froid)" : "Hayır"}
                  ipucu="sys.sql_modules"
                />
              </div>
              <p className="mt-3 text-xs text-slate-500">
                Prosedür ile UDF aynı kuralları uygular. UDF, SYSDATETIME() gibi zamana bağlı fonksiyon kullanmadığı için SQL Server
                tarafından sorguya gömülebilir (scalar UDF inlining).
              </p>
              <SqlKutusu sonuc={fonksiyon.sonuc} />
            </Kart>
          </div>
        </>
      )}
    </>
  );
}
