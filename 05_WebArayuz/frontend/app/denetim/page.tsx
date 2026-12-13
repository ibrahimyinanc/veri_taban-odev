"use client";

import { useState } from "react";
import { sorguDizesi, useVeri } from "@/lib/api";
import { jsonGuzel } from "@/lib/bicim";
import { Alan, Buton, HataKutusu, Kart, SayfaBasligi, Secim, Sekmeler, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

type Sekme = "islem" | "hata";

export default function DenetimSayfasi() {
  const [sekme, setSekme] = useState<Sekme>("islem");
  const [tablo, setTablo] = useState("");
  const islem = useVeri(sekme === "islem" ? `/api/denetim/islem${sorguDizesi({ tablo, adet: 200 })}` : null);
  const hata = useVeri(sekme === "hata" ? "/api/denetim/hata" : null);
  const aktif = sekme === "islem" ? islem : hata;

  return (
    <>
      <SayfaBasligi
        baslik="Denetim Kayıtları"
        aciklama="Prosedürler ve trigger, yaptıkları değişikliklerin eski ve yeni değerlerini JSON olarak denetim.IslemLog'a yazar. TRY/CATCH bloklarında yakalanan hatalar XACT_STATE() değeri ve parametrelerle birlikte denetim.HataLog'a kaydedilir."
        nesneler={["denetim.IslemLog", "denetim.HataLog", "denetim.usp_HataKaydet", "XACT_STATE()"]}
      />
      <Sekmeler<Sekme>
        secili={sekme}
        degistir={setSekme}
        sekmeler={[
          { anahtar: "islem", etiket: "İşlem kayıtları" },
          { anahtar: "hata", etiket: "Hata kayıtları" },
        ]}
      />
      <Kart
        sag={
          <div className="flex items-end gap-2">
            {sekme === "islem" && (
              <div className="w-48">
                <Alan etiket="Tablo">
                  <Secim value={tablo} onChange={(e) => setTablo(e.target.value)}>
                    <option value="">Tümü</option>
                    <option value="Arac">filo.Arac</option>
                    <option value="KiralamaSozlesme">kiralama.KiralamaSozlesme</option>
                    <option value="Rezervasyon">kiralama.Rezervasyon</option>
                  </Secim>
                </Alan>
              </div>
            )}
            <Buton tur="ikincil" onClick={() => void aktif.yenile()}>
              Yenile
            </Buton>
          </div>
        }
        baslik={sekme === "islem" ? "denetim.IslemLog" : "denetim.HataLog"}
      >
        <HataKutusu hata={aktif.hata} />
        <Yukleniyor aktif={aktif.yukleniyor} />
        {sekme === "islem" ? (
          <Tablo
            satirlar={(islem.veri ?? []).map((s) => ({ ...s, EskiDeger: jsonGuzel(s.EskiDeger), YeniDeger: jsonGuzel(s.YeniDeger) }))}
            yukseklik="max-h-[40rem]"
          />
        ) : (
          <Tablo satirlar={hata.veri} yukseklik="max-h-[40rem]" />
        )}
        <SqlKutusu sonuc={aktif.sonuc} />
      </Kart>
    </>
  );
}
