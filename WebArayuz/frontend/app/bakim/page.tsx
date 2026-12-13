"use client";

import { gonder, useIslem, useVeri, type Satir } from "@/lib/api";
import { bicimle } from "@/lib/bicim";
import { BilgiKutusu, Buton, Gosterge, HataKutusu, Kart, SayfaBasligi, SqlKutusu, Tablo } from "@/components/ui";

type Kiyas = { sureler: Satir[]; dogrulama: Satir | null };

export default function BakimSayfasi() {
  const kiyas = useIslem<Kiyas>();
  const calistirma = useIslem<Satir>();
  const gecikmeler = useVeri("/api/bakim/gecikmeler");
  const planli = useVeri("/api/bakim/planli");

  const karsilastir = () => void kiyas.calistir(() => gonder<Kiyas>("/api/bakim/karsilastir"));

  const kaliciCalistir = (yontem: "setbased" | "cursor") => {
    if (!window.confirm("Ay sonu kontrolü KALICI olarak çalıştırılacak (gecikme cezaları ve bakım planları yazılır). Devam edilsin mi?")) return;
    void calistirma.calistir(() => gonder<Satir>(`/api/bakim/ay-sonu?yontem=${yontem}`)).then(() => {
      void gecikmeler.yenile();
      void planli.yenile();
    });
  };

  const cursor = kiyas.veri?.sureler.find((s) => String(s.Yontem).startsWith("Cursor"));
  const set = kiyas.veri?.sureler.find((s) => String(s.Yontem).startsWith("Set"));
  const fark = Number(kiyas.veri?.dogrulama?.FarkSayisi ?? -1);

  return (
    <>
      <SayfaBasligi
        baslik="Ay Sonu Kontrolü: Cursor ve Set-based"
        aciklama="Aynı iş iki yöntemle yapılır: gecikmeli iadelere ceza (müşterinin önceki sözleşmesi de geç kaldıysa daha yüksek çarpan) ve bakımı/muayenesi gelen araçlara bakım planı. Kıyaslama iki yöntemi ayrı transaction'larda çalıştırıp ROLLBACK eder; veri değişmez."
        nesneler={["CURSOR LOCAL FAST_FORWARD", "LAG() OVER (PARTITION BY ...)", "IS NOT DISTINCT FROM", "kiralama.usp_AySonuKontrol_Karsilastir"]}
      />

      <Kart
        baslik="Performans kıyaslaması"
        sag={
          <Buton onClick={karsilastir} disabled={kiyas.calisiyor}>
            {kiyas.calisiyor ? "Çalışıyor…" : "İki yöntemi kıyasla"}
          </Buton>
        }
      >
        <HataKutusu hata={kiyas.hata} />
        {!kiyas.veri ? (
          <BilgiKutusu>Butona basınca cursor ve set-based prosedürler aynı veride çalışır, süreleri ve sonuçları karşılaştırılır.</BilgiKutusu>
        ) : (
          <>
            <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
              <Gosterge etiket="Cursor süresi" deger={`${bicimle(cursor?.SureMs)} ms`} />
              <Gosterge etiket="Set-based süresi" deger={`${bicimle(set?.SureMs)} ms`} />
              <Gosterge etiket="Set-based kaç kat hızlı" deger={`${bicimle(set?.HizKati)}×`} />
              <Gosterge etiket="Sonuç farkı" deger={bicimle(fark)} ipucu="0 = birebir aynı sonuç" vurgu={fark !== 0} />
            </div>
            <div className="mt-4">
              <Tablo satirlar={kiyas.veri.sureler} />
            </div>
            <div className="mt-3">
              <BilgiKutusu tur={fark === 0 ? "basari" : "uyari"}>
                {String(kiyas.veri.dogrulama?.Sonuc ?? "")} {String(kiyas.veri.dogrulama?.Aciklama ?? "")}
              </BilgiKutusu>
            </div>
            <SqlKutusu sonuc={kiyas.sonuc} />
          </>
        )}
      </Kart>

      <Kart
        className="mt-6"
        baslik="Kalıcı çalıştırma"
        aciklama="SQL Agent job'ı her ayın son günü set-based prosedürü çalıştırır. Buradan elle de çalıştırılabilir."
        sag={
          <div className="flex gap-2">
            <Buton tur="ikincil" onClick={() => kaliciCalistir("cursor")} disabled={calistirma.calisiyor}>
              Cursor ile çalıştır
            </Buton>
            <Buton onClick={() => kaliciCalistir("setbased")} disabled={calistirma.calisiyor}>
              Set-based çalıştır
            </Buton>
          </div>
        }
      >
        <HataKutusu hata={calistirma.hata} />
        {calistirma.veri && <Tablo satirlar={[calistirma.veri]} />}
        <SqlKutusu sonuc={calistirma.sonuc} />

        <h3 className="mb-2 mt-6 text-xs font-medium text-slate-600">İade zamanı geçmiş sözleşmeler</h3>
        <Tablo satirlar={gecikmeler.veri} bos="Gecikmiş sözleşme yok." />

        <h3 className="mb-2 mt-6 text-xs font-medium text-slate-600">Planlanan / devam eden bakımlar</h3>
        <Tablo satirlar={planli.veri} bos="Planlı bakım yok." />
      </Kart>
    </>
  );
}
