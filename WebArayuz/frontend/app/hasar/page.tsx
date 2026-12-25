"use client";

import { useState } from "react";
import { gonder, sorguDizesi, useIslem, useVeri, type Satir } from "@/lib/api";
import { jsonGuzel, para } from "@/lib/bicim";
import {
  Alan, BilgiKutusu, Buton, DurumRozeti, Girdi, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu, Tablo,
} from "@/components/ui";

type HasarSonuc = { arac: Satir | null; loglar: Satir[]; bakim: Satir | null };

const SEVIYELER = ["Hafif", "Orta", "Ağır", "Pert"];
const TURLER = ["Çarpma", "Çizik", "Göçük", "Cam Kırığı", "Lastik", "Mekanik", "Dolu", "Sel", "Hırsızlık", "Vandalizm", "Diğer"];

export default function HasarSayfasi() {
  const [ara, setAra] = useState("");
  const araclar = useVeri(`/api/araclar/liste${sorguDizesi({ ara })}`);
  const [aracId, setAracId] = useState("");
  const [seviye, setSeviye] = useState("Ağır");
  const [tur, setTur] = useState("Çarpma");
  const [maliyet, setMaliyet] = useState("45000");
  const [aciklama, setAciklama] = useState("Sunum demosu: ön tampon ve far grubu hasarlı");
  const [kusur, setKusur] = useState("100");
  const [sigorta, setSigorta] = useState(false);
  const kayit = useIslem<HasarSonuc>();
  const sonHasarlar = useVeri("/api/hasar/son");

  const kaydet = () =>
    void kayit
      .calistir(() =>
        gonder<HasarSonuc>("/api/hasar", {
          aracId: Number(aracId),
          sozlesmeId: null,
          seviye,
          tur,
          aciklama,
          tahminiMaliyet: Number(maliyet),
          musteriKusurOrani: Number(kusur || 0),
          sigortaKarsiladiMi: sigorta,
        }),
      )
      .then(() => {
        void araclar.yenile();
        void sonHasarlar.yenile();
      });

  const a = kayit.veri?.arac;

  return (
    <>
      <SayfaBasligi
        baslik="Hasar Kaydı"
        aciklama="Hasar kaydı eklemek AFTER INSERT trigger'ını tetikler. Ağır hasarda aracın durumu otomatik 'Bakımda' (Pert'te 'Hizmet Dışı') olur, onarım bakımı planlanır ve eski/yeni değerler JSON olarak denetim.IslemLog'a yazılır."
        nesneler={["hasar.trg_HasarKaydi_AgirHasar (AFTER INSERT)", "IS DISTINCT FROM", "FOR JSON PATH", "denetim.IslemLog"]}
      />

      <div className="grid gap-6 xl:grid-cols-[1fr_1.3fr]">
        <Kart baslik="Yeni hasar kaydı">
          <div className="space-y-3">
            <div className="grid gap-3 sm:grid-cols-2">
              <Alan etiket="Plaka ara">
                <Girdi value={ara} placeholder="ör. 34 A" onChange={(e) => setAra(e.target.value)} />
              </Alan>
              <Alan etiket="Araç">
                <Secim value={aracId} onChange={(e) => setAracId(e.target.value)}>
                  <option value="">Seçin…</option>
                  {(araclar.veri ?? []).map((x) => (
                    <option key={String(x.AracID)} value={String(x.AracID)}>
                      {String(x.Plaka)} — {String(x.Model)} — {String(x.Durum)}
                    </option>
                  ))}
                </Secim>
              </Alan>
              <Alan etiket="Hasar seviyesi">
                <Secim value={seviye} onChange={(e) => setSeviye(e.target.value)}>
                  {SEVIYELER.map((s) => (
                    <option key={s}>{s}</option>
                  ))}
                </Secim>
              </Alan>
              <Alan etiket="Hasar türü">
                <Secim value={tur} onChange={(e) => setTur(e.target.value)}>
                  {TURLER.map((t) => (
                    <option key={t}>{t}</option>
                  ))}
                </Secim>
              </Alan>
              <Alan etiket="Tahmini maliyet (TL)">
                <Girdi type="number" min={0} value={maliyet} onChange={(e) => setMaliyet(e.target.value)} />
              </Alan>
              <Alan etiket="Müşteri kusur oranı (%)">
                <Girdi type="number" min={0} max={100} value={kusur} onChange={(e) => setKusur(e.target.value)} />
              </Alan>
            </div>
            <label className="flex items-center gap-2 text-sm text-slate-700">
              <input type="checkbox" checked={sigorta} onChange={(e) => setSigorta(e.target.checked)} />
              Sigorta karşılıyor (müşteriye kusur payının yalnızca %20'si yansır)
            </label>
            <Alan etiket="Açıklama">
              <Girdi value={aciklama} onChange={(e) => setAciklama(e.target.value)} />
            </Alan>
            <Buton className="w-full" onClick={kaydet} disabled={!aracId || kayit.calisiyor}>
              {kayit.calisiyor ? "Kaydediliyor…" : "Hasarı kaydet (INSERT)"}
            </Buton>
            <p className="text-xs text-slate-500">
              Hafif veya Orta hasarda trigger araç durumunu değiştirmez. Farkı görmek için iki seviyeyi de deneyin.
              Araç kiradaysa hasar açık sözleşmesine ve müşterisine bağlanır; müşteri payı iadede depozitodan tahsil edilir.
              Kirada değilse kusur oranı 0 kabul edilir.
            </p>
            <HataKutusu hata={kayit.hata} />
          </div>
        </Kart>

        <Kart baslik="Trigger sonucu">
          {!kayit.veri ? (
            <BilgiKutusu>Kayıt eklendiğinde aracın önceki ve yeni durumu, trigger'ın yazdığı denetim kayıtları burada görünür.</BilgiKutusu>
          ) : (
            <div className="space-y-4">
              <div className="flex items-center gap-3 text-sm">
                <span className="font-medium">{String(a?.Plaka ?? "")}</span>
                <DurumRozeti durum={String(a?.OncekiDurum ?? "")} />
                <span className="text-slate-400">→</span>
                <DurumRozeti durum={String(a?.YeniDurum ?? "")} />
                <span className="text-xs text-slate-500">HasarID {String(a?.HasarID ?? "")}</span>
              </div>
              <BilgiKutusu>
                {a?.SozlesmeNo
                  ? <>Sözleşme <b>{String(a.SozlesmeNo)}</b> ile ilişkilendirildi · kusur %{String(a.MusteriKusurOrani)}
                      {a.SigortaKarsiladiMi ? " · sigortalı" : ""} · tahmini müşteri payı <b>{para(a.TahminiMusteriPayi)}</b> (iadede depozitodan tahsil edilir)</>
                  : "Araçta açık sözleşme yok; hasar şirket adına kaydedildi (müşteri payı yok)."}
              </BilgiKutusu>
              {a?.OncekiDurum === a?.YeniDurum && (
                <BilgiKutusu tur="uyari">Araç durumu değişmedi (hafif/orta hasar ya da araç zaten bu durumdaydı).</BilgiKutusu>
              )}
              <div>
                <h3 className="mb-1 text-xs font-medium text-slate-600">Yeni denetim kayıtları (denetim.IslemLog)</h3>
                <Tablo
                  satirlar={(kayit.veri.loglar ?? []).map((l) => ({ ...l, EskiDeger: jsonGuzel(l.EskiDeger), YeniDeger: jsonGuzel(l.YeniDeger) }))}
                  sutunlar={["LogID", "Tablo", "IslemTipi", "KayitID", "EskiDeger", "YeniDeger", "KaynakNesne"]}
                  bos="Trigger denetim kaydı yazmadı."
                />
              </div>
              {kayit.veri.bakim && (
                <div>
                  <h3 className="mb-1 text-xs font-medium text-slate-600">Aracın son bakım kaydı (filo.AracBakim)</h3>
                  <Tablo satirlar={[kayit.veri.bakim]} />
                </div>
              )}
              <SqlKutusu sonuc={kayit.sonuc} />
            </div>
          )}
        </Kart>
      </div>

      <Kart className="mt-6" baslik="Son hasar kayıtları" sag={<Buton tur="ikincil" onClick={() => void sonHasarlar.yenile()}>Yenile</Buton>}>
        <HataKutusu hata={sonHasarlar.hata} />
        <Tablo satirlar={sonHasarlar.veri} />
      </Kart>
    </>
  );
}
