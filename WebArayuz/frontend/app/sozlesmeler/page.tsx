"use client";

import Link from "next/link";
import { gonder, useIslem, useVeri, type Satir } from "@/lib/api";
import { BilgiKutusu, Buton, HataKutusu, Kart, SayfaBasligi, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

type CheckSonuc = { engellendi: boolean; hataNo: number | null; mesaj: string };
type NotSonuc = { etkilenenSatir: number };

export default function SozlesmelerSayfasi() {
  const liste = useVeri("/api/sozlesmeler/aktif");
  const checkTesti = useIslem<CheckSonuc>();
  const notIslemi = useIslem<NotSonuc>();

  const notEkle = (s: Satir) => {
    const not = window.prompt(`${String(s.SozlesmeNo)} için not:`, String(s.Notlar ?? ""));
    if (not === null) return;
    void notIslemi
      .calistir(() => gonder<NotSonuc>(`/api/sozlesmeler/aktif/${String(s.SozlesmeID)}/not`, { not }, "PUT"))
      .then(() => liste.yenile());
  };

  const checkOptionDene = (s: Satir) =>
    void checkTesti.calistir(() => gonder<CheckSonuc>(`/api/sozlesmeler/aktif/${String(s.SozlesmeID)}/check-option-testi`));

  return (
    <>
      <SayfaBasligi
        baslik="Aktif Sözleşmeler"
        aciklama="Güncellenebilir view: tek tabloya dayandığı için üzerinden UPDATE yapılabilir. WITH CHECK OPTION, view üzerinden yapılan bir değişikliğin satırı view'ın dışına çıkarmasını (ör. Durum = 'Tamamlandı') engeller."
        nesneler={["kiralama.vAktifSozlesmeler", "WITH CHECK OPTION", "Msg 550"]}
      />

      {(checkTesti.veri || checkTesti.hata) && (
        <Kart className="mb-6" baslik="WITH CHECK OPTION testi">
          <HataKutusu hata={checkTesti.hata} />
          {checkTesti.veri && (
            <BilgiKutusu tur={checkTesti.veri.engellendi ? "basari" : "uyari"}>
              {checkTesti.veri.engellendi ? (
                <>
                  <b>Güncelleme engellendi (Hata {checkTesti.veri.hataNo}).</b> {checkTesti.veri.mesaj}
                  <br />
                  <span className="text-xs">İşlem ROLLBACK edildi; sözleşme hâlâ aktif. Sözleşme kapatma yalnızca ana tablo üzerinden yapılmalıdır.</span>
                </>
              ) : (
                checkTesti.veri.mesaj
              )}
            </BilgiKutusu>
          )}
          <SqlKutusu sonuc={checkTesti.sonuc} acik />
        </Kart>
      )}

      {notIslemi.veri && (
        <div className="mb-4">
          <BilgiKutusu tur="basari">
            View üzerinden güncelleme başarılı ({notIslemi.veri.etkilenenSatir} satır). Satır view'ın içinde kaldığı için CHECK OPTION izin verdi.
          </BilgiKutusu>
          <SqlKutusu sonuc={notIslemi.sonuc} />
        </div>
      )}
      <HataKutusu hata={notIslemi.hata} />

      <Kart
        baslik="kiralama.vAktifSozlesmeler"
        aciklama="Kırmızı satırların planlanan iade zamanı geçmiştir; Ay Sonu Kontrolü sayfasında 'Gecikmede' durumuna alınır."
        sag={
          <Buton tur="ikincil" onClick={() => void liste.yenile()} disabled={liste.yukleniyor}>
            Yenile
          </Buton>
        }
      >
        <HataKutusu hata={liste.hata} />
        <Yukleniyor aktif={liste.yukleniyor} />
        <Tablo
          satirlar={liste.veri}
          bos="Aktif sözleşme yok."
          satirSinifi={(s) => (Number(s.GecikmisMi) === 1 ? "bg-rose-50/60" : "")}
          satirSonu={(s) => (
            <div className="flex justify-end gap-1.5">
              <Buton tur="ikincil" onClick={() => notEkle(s)}>
                Not ekle
              </Buton>
              <Buton tur="ikincil" onClick={() => checkOptionDene(s)}>
                CHECK OPTION testi
              </Buton>
              <Link
                href={`/iade?sozlesme=${String(s.SozlesmeID)}`}
                className="inline-flex items-center rounded-lg bg-teal-600 px-3.5 py-2 text-sm font-medium text-white shadow-sm hover:bg-teal-700"
              >
                İade al
              </Link>
            </div>
          )}
        />
        <SqlKutusu sonuc={liste.sonuc} />
      </Kart>
    </>
  );
}
