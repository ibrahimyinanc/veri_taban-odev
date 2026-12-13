"use client";

import { useMemo, useState } from "react";
import { api, gonder, sorguDizesi, useIslem, useVeri, type Satir } from "@/lib/api";
import { bicimle, gunEkle, para, yerelGirdi } from "@/lib/bicim";
import {
  Alan, BilgiKutusu, Buton, Girdi, Gosterge, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu, Tablo,
} from "@/components/ui";

type KiralamaSonuc = { ciktilar: Satir; sonuc: Satir | null };
type DemoSonuc = { arac: Satir; izolasyon: string; oturumlar: Satir[]; hataLog: Satir[] };

const ODEME_YONTEMLERI = ["Kredi Kartı", "Banka Kartı", "Nakit", "Havale/EFT", "Cari Hesap"];

export default function KiralamaSayfasi() {
  return (
    <>
      <SayfaBasligi
        baslik="Kiralama ve Ödeme"
        aciklama="Tek bir explicit transaction içinde: aracı atomik olarak al, rezervasyonu aç, fiyatı hesapla, ek hizmet ve kuponu işle, sözleşmeyi, depozito blokesini, ödemeyi ve denetim kaydını yaz. Herhangi bir adım hata verirse SET XACT_ABORT ON ile her şey geri alınır."
        nesneler={["kiralama.usp_AracKiralaVeOde", "SET XACT_ABORT ON", "TRY / CATCH + XACT_STATE()", "RCSI / SNAPSHOT", "filo.fn_SubeMusaitAraclar()"]}
      />
      <KiralamaFormu />
      <EszamanlilikDemosu />
    </>
  );
}

function KiralamaFormu() {
  const subeler = useVeri("/api/subeler");
  const ekHizmetler = useVeri("/api/ekhizmetler");
  const kuponlar = useVeri("/api/kuponlar/aktif");

  const [subeId, setSubeId] = useState("1");
  const [iade, setIade] = useState(yerelGirdi(gunEkle(3)));
  const araclar = useIslem();
  const [arac, setArac] = useState<Satir | null>(null);

  const [musteriAra, setMusteriAra] = useState("");
  const kategoriId = arac ? String(arac.KategoriID) : "";
  const musteriler = useVeri(arac ? `/api/musteriler${sorguDizesi({ ara: musteriAra, kategoriId })}` : null);
  const [musteriId, setMusteriId] = useState("");

  const personel = useVeri(`/api/personel?subeId=${subeId}`);
  const [personelId, setPersonelId] = useState("");

  const [secilenEk, setSecilenEk] = useState<Record<number, number>>({});
  const [kupon, setKupon] = useState("");
  const [odeme, setOdeme] = useState("Kredi Kartı");
  const [kart, setKart] = useState("4417");
  const [taksit, setTaksit] = useState("1");
  const [snapshot, setSnapshot] = useState(false);

  const kiralama = useIslem<KiralamaSonuc>();

  const araclariGetir = () => {
    setArac(null);
    setMusteriId("");
    void araclar.calistir(() =>
      api(`/api/araclar/musait-tarih${sorguDizesi({ subeId, alis: yerelGirdi(new Date()), iade })}`),
    );
  };

  const secilenMusteri = useMemo(
    () => (musteriler.veri ?? []).find((m) => String(m.MusteriID) === musteriId),
    [musteriler.veri, musteriId],
  );

  const kirala = () => {
    if (!arac) return;
    void kiralama
      .calistir(() =>
        gonder<KiralamaSonuc>("/api/kiralama", {
          musteriId: Number(musteriId),
          aracId: Number(arac.AracID),
          personelId: Number(personelId || personel.veri?.[0]?.PersonelID),
          planlananBitis: iade,
          odemeYontemi: odeme,
          kuponKodu: kupon || null,
          ekHizmetler: Object.entries(secilenEk).map(([id, adet]) => ({ ekHizmetId: Number(id), adet })),
          kartSonDortHane: odeme.includes("Kart") ? kart : null,
          taksitSayisi: odeme === "Kredi Kartı" ? Number(taksit) : 1,
          snapshot,
        }),
      )
      .then((s) => {
        if (s) araclariGetir();
      });
  };

  const hazir = !!arac && !!musteriId && (!!personelId || !!personel.veri?.length);
  const s = kiralama.veri?.sonuc ?? {};

  return (
    <div className="grid gap-6 xl:grid-cols-[1.4fr_1fr]">
      <Kart baslik="1. Araç seç" aciklama="Kiralama şimdi başlar; müsaitlik ve fiyat iTVF ile hesaplanır.">
        <div className="mb-3 grid gap-3 sm:grid-cols-3">
          <Alan etiket="Şube">
            <Secim value={subeId} onChange={(e) => { setSubeId(e.target.value); setPersonelId(""); }}>
              {(subeler.veri ?? []).map((x) => (
                <option key={String(x.SubeID)} value={String(x.SubeID)}>
                  {String(x.SubeAdi)}
                </option>
              ))}
            </Secim>
          </Alan>
          <Alan etiket="Planlanan iade">
            <Girdi type="datetime-local" value={iade} onChange={(e) => setIade(e.target.value)} />
          </Alan>
          <div className="flex items-end">
            <Buton className="w-full" onClick={araclariGetir} disabled={araclar.calisiyor}>
              {araclar.calisiyor ? "Aranıyor…" : "Müsait araçları getir"}
            </Buton>
          </div>
        </div>
        <HataKutusu hata={araclar.hata} />
        <Tablo
          satirlar={araclar.veri}
          sutunlar={["Plaka", "MarkaAdi", "ModelAdi", "KategoriAdi", "VitesTipi", "MevcutDurum", "DinamikCarpan", "HesaplananGunlukFiyat", "TahminiToplamFiyat"]}
          bos="Şube ve iade tarihini seçip araçları getirin."
          yukseklik="max-h-80"
          satirSinifi={(x) => (arac && x.AracID === arac.AracID ? "bg-teal-50" : "")}
          satirSonu={(x) => (
            <Buton tur={arac?.AracID === x.AracID ? "ana" : "ikincil"} onClick={() => { setArac(x); setMusteriId(""); }}>
              {arac?.AracID === x.AracID ? "Seçildi" : "Seç"}
            </Buton>
          )}
        />
      </Kart>

      <Kart baslik="2. Müşteri, ek hizmet ve ödeme">
        {!arac ? (
          <BilgiKutusu>Önce soldan bir araç seçin.</BilgiKutusu>
        ) : (
          <div className="space-y-3">
            <BilgiKutusu>
              <b>{String(arac.Plaka)}</b> — {String(arac.MarkaAdi)} {String(arac.ModelAdi)} ({String(arac.KategoriAdi)}) ·{" "}
              {para(arac.HesaplananGunlukFiyat)} / gün
            </BilgiKutusu>

            <div className="grid gap-3 sm:grid-cols-2">
              <Alan etiket="Müşteri ara" aciklama="Yalnızca bu kategorinin yaş / ehliyet şartını sağlayanlar listelenir.">
                <Girdi value={musteriAra} placeholder="Ad, soyad, e-posta veya ID" onChange={(e) => setMusteriAra(e.target.value)} />
              </Alan>
              <Alan etiket="Müşteri">
                <Secim value={musteriId} onChange={(e) => setMusteriId(e.target.value)}>
                  <option value="">Seçin…</option>
                  {(musteriler.veri ?? []).map((m) => (
                    <option key={String(m.MusteriID)} value={String(m.MusteriID)}>
                      {String(m.AdSoyad)} {m.FirmaUnvani ? `(${String(m.FirmaUnvani)})` : ""} {m.KaraListedeMi ? "— KARA LİSTE" : ""}
                    </option>
                  ))}
                </Secim>
              </Alan>
            </div>

            <Alan etiket="Personel">
              <Secim value={personelId} onChange={(e) => setPersonelId(e.target.value)}>
                {(personel.veri ?? []).map((p) => (
                  <option key={String(p.PersonelID)} value={String(p.PersonelID)}>
                    {String(p.AdSoyad)} — {String(p.Unvan)}
                  </option>
                ))}
              </Secim>
            </Alan>

            <div>
              <span className="mb-1 block text-xs font-medium text-slate-600">Ek hizmetler (OPENJSON ile işlenir)</span>
              <div className="grid grid-cols-2 gap-1.5">
                {(ekHizmetler.veri ?? []).map((e) => {
                  const id = Number(e.EkHizmetID);
                  return (
                    <label key={id} className="flex items-center gap-2 text-xs text-slate-700">
                      <input
                        type="checkbox"
                        checked={id in secilenEk}
                        onChange={(ev) =>
                          setSecilenEk((o) => {
                            const y = { ...o };
                            if (ev.target.checked) y[id] = 1;
                            else delete y[id];
                            return y;
                          })
                        }
                      />
                      {String(e.HizmetAdi)} <span className="text-slate-400">({para(e.Ucret)} {String(e.UcretTipi).toLowerCase()})</span>
                    </label>
                  );
                })}
              </div>
            </div>

            <div className="grid gap-3 sm:grid-cols-2">
              <Alan etiket="Kupon">
                <Secim value={kupon} onChange={(e) => setKupon(e.target.value)}>
                  <option value="">Kupon yok</option>
                  {(kuponlar.veri ?? []).map((k) => (
                    <option key={String(k.KuponKodu)} value={String(k.KuponKodu)}>
                      {String(k.KuponKodu)}
                    </option>
                  ))}
                </Secim>
              </Alan>
              <Alan etiket="Ödeme yöntemi">
                <Secim value={odeme} onChange={(e) => setOdeme(e.target.value)}>
                  {ODEME_YONTEMLERI.map((o) => (
                    <option key={o}>{o}</option>
                  ))}
                </Secim>
              </Alan>
              {odeme.includes("Kart") && (
                <Alan etiket="Kartın son 4 hanesi">
                  <Girdi value={kart} maxLength={4} onChange={(e) => setKart(e.target.value.replace(/\D/g, ""))} />
                </Alan>
              )}
              {odeme === "Kredi Kartı" && (
                <Alan etiket="Taksit">
                  <Secim value={taksit} onChange={(e) => setTaksit(e.target.value)}>
                    {[1, 2, 3, 6, 9, 12].map((t) => (
                      <option key={t} value={t}>
                        {t === 1 ? "Peşin" : `${t} taksit`}
                      </option>
                    ))}
                  </Secim>
                </Alan>
              )}
            </div>

            <label className="flex items-center gap-2 text-sm text-slate-700">
              <input type="checkbox" checked={snapshot} onChange={(e) => setSnapshot(e.target.checked)} />
              SNAPSHOT izolasyonunda çalıştır <span className="text-xs text-slate-400">(varsayılan: READ COMMITTED + RCSI)</span>
            </label>

            {secilenMusteri?.MusteriTipi === "Kurumsal" && (
              <p className="text-xs text-slate-500">Kurumsal müşteri: sözleşmedeki indirim oranı otomatik uygulanır; Cari Hesap seçilebilir.</p>
            )}

            <Buton className="w-full" onClick={kirala} disabled={!hazir || kiralama.calisiyor}>
              {kiralama.calisiyor ? "İşleniyor…" : "Kirala ve öde"}
            </Buton>
            <HataKutusu hata={kiralama.hata} />
          </div>
        )}
      </Kart>

      {kiralama.veri && (
        <Kart className="xl:col-span-2" baslik="Sözleşme oluşturuldu" aciklama="Prosedürün OUTPUT parametreleri ve sonuç kümesi">
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4 xl:grid-cols-7">
            <Gosterge etiket="@SozlesmeNo OUTPUT" deger={bicimle(kiralama.veri.ciktilar.SozlesmeNo)} />
            <Gosterge etiket="@OdenenTutar OUTPUT" deger={para(kiralama.veri.ciktilar.OdenenTutar)} />
            <Gosterge etiket="Gün" deger={bicimle(s.GunSayisi)} />
            <Gosterge etiket="Günlük ücret" deger={para(s.GunlukUcret)} />
            <Gosterge etiket="İndirim" deger={para(s.IndirimTutari)} />
            <Gosterge etiket="Bloke depozito" deger={para(s.BlokeDepozito)} />
            <Gosterge etiket="İzolasyon / deneme" deger={`${bicimle(s.DenemeSayisi)}×`} ipucu={String(s.IzolasyonSeviyesi ?? "")} />
          </div>
          <SqlKutusu sonuc={kiralama.sonuc} />
        </Kart>
      )}
    </div>
  );
}

function EszamanlilikDemosu() {
  const demo = useIslem<DemoSonuc>();
  const calistir = (snapshot: boolean) =>
    void demo.calistir(() => gonder<DemoSonuc>("/api/kiralama/eszamanlilik-demo", { snapshot }));

  return (
    <Kart
      className="mt-6"
      baslik="Eşzamanlılık demosu: aynı araç, iki müşteri, aynı an"
      aciklama="İki ayrı bağlantı aynı müsait aracı aynı anda kiralamaya çalışır. Atomik UPDATE ... WHERE Durum = N'Müsait' sayesinde yalnızca biri kazanır. Not: kazanan oturum gerçek bir kiralama oluşturur."
      sag={
        <div className="flex gap-2">
          <Buton tur="ikincil" onClick={() => calistir(false)} disabled={demo.calisiyor}>
            READ COMMITTED (RCSI)
          </Buton>
          <Buton tur="ikincil" onClick={() => calistir(true)} disabled={demo.calisiyor}>
            SNAPSHOT
          </Buton>
        </div>
      }
    >
      <HataKutusu hata={demo.hata} />
      {demo.calisiyor && <p className="text-sm text-slate-500">İki oturum çalışıyor…</p>}
      {demo.veri && (
        <>
          <p className="mb-3 text-sm text-slate-700">
            Araç: <b>{String(demo.veri.arac.Plaka)}</b> — {String(demo.veri.arac.MarkaAdi)} {String(demo.veri.arac.ModelAdi)} (
            {String(demo.veri.arac.SubeAdi)}) · İzolasyon: <b>{demo.veri.izolasyon}</b>
          </p>
          <div className="grid gap-3 md:grid-cols-2">
            {demo.veri.oturumlar.map((o) => (
              <div
                key={String(o.Oturum)}
                className={`rounded-lg border px-4 py-3 text-sm ${o.Basarili ? "border-emerald-200 bg-emerald-50" : "border-rose-200 bg-rose-50"}`}
              >
                <div className="flex justify-between font-medium">
                  <span>
                    Oturum {String(o.Oturum)} · Müşteri {String(o.MusteriID)}
                  </span>
                  <span className="tabular-nums">{String(o.SureMs)} ms</span>
                </div>
                <div className="mt-1">
                  {o.Basarili ? (
                    <>
                      Başarılı — sözleşme <b>{String(o.SozlesmeNo)}</b>, deneme sayısı {bicimle(o.DenemeSayisi)}
                    </>
                  ) : (
                    <>
                      Reddedildi — <b>Hata {String(o.HataNo)}</b>: {String(o.Mesaj)}
                    </>
                  )}
                </div>
              </div>
            ))}
          </div>
          <h3 className="mb-2 mt-4 text-xs font-medium text-slate-600">denetim.HataLog (son 1 dakika)</h3>
          <Tablo satirlar={demo.veri.hataLog} bos="Hata kaydı yok." />
          <SqlKutusu sonuc={demo.sonuc} />
        </>
      )}
    </Kart>
  );
}
