"use client";

import { useEffect, useMemo, useState, type ReactNode } from "react";
import Link from "next/link";
import { AlarmClock, CheckCircle2, Fuel, Gauge, Search, ShieldAlert, Undo2 } from "lucide-react";
import { gonder, sorguDizesi, useIslem, useVeri, type Satir } from "@/lib/api";
import { bicimle, para, yerelGirdi } from "@/lib/bicim";
import {
  Alan,
  BilgiKutusu,
  Buton,
  DurumRozeti,
  Girdi,
  HataKutusu,
  Kart,
  SayfaBasligi,
  Secim,
  SqlKutusu,
  Yukleniyor,
} from "@/components/ui";

type IadeSonuc = { ciktilar: { EkTahsilat: number | null; IadeEdilenDepozito: number | null }; sonuc: Satir | null };

const YONTEMLER = ["Kredi Kartı", "Banka Kartı", "Nakit", "Havale/EFT", "Cari Hesap"];
const YAKIT_YUZDE_UCRETI = 25; // prosedürdeki varsayılan @YakitYuzdeUcreti ile aynı

const sayi = (v: unknown) => Number(v ?? 0);

export default function IadeSayfasi() {
  const [ara, setAra] = useState("");
  const [aranan, setAranan] = useState("");
  const liste = useVeri(`/api/iade/bekleyen${sorguDizesi({ ara: aranan })}`);
  const subeler = useVeri("/api/subeler");

  const [seciliId, setSeciliId] = useState<number | null>(null);
  const secili = useMemo(
    () => (liste.veri ?? []).find((s) => sayi(s.SozlesmeID) === seciliId) ?? null,
    [liste.veri, seciliId],
  );

  // Sözleşmeler sayfasından ?sozlesme=ID ile gelinirse onu seç
  useEffect(() => {
    const id = Number(new URLSearchParams(window.location.search).get("sozlesme"));
    if (id) setSeciliId(id);
  }, []);

  /* ------------------------------------------------ form */
  const [iadeKm, setIadeKm] = useState("");
  const [iadeYakit, setIadeYakit] = useState(100);
  const [iadeTarihi, setIadeTarihi] = useState(yerelGirdi(new Date()));
  const [subeId, setSubeId] = useState("");
  const [personelId, setPersonelId] = useState("");
  const [yontem, setYontem] = useState("Kredi Kartı");
  const [kart, setKart] = useState("4242");
  const personel = useVeri(subeId ? `/api/personel?subeId=${subeId}` : null);
  const iade = useIslem<IadeSonuc>();

  // Sözleşme seçildiğinde formu makul değerlerle doldur
  useEffect(() => {
    if (!secili) return;
    const gun = Math.max(1, Math.ceil((Date.now() - new Date(String(secili.BaslangicTarihi)).getTime()) / 86400000));
    setIadeKm(String(sayi(secili.BaslangicKm) + gun * 180));
    setIadeYakit(Math.max(10, sayi(secili.BaslangicYakit) - 15));
    setIadeTarihi(yerelGirdi(new Date()));
    setSubeId(String(secili.IadeSubeID));
    setPersonelId("");
    iade.setSonuc(null);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [secili?.SozlesmeID]);

  /* ------------------------------------------------ canlı ön hesap (kesin tutarı prosedür hesaplar) */
  const onHesap = useMemo(() => {
    if (!secili) return null;
    const bas = new Date(String(secili.BaslangicTarihi)).getTime();
    const plan = new Date(String(secili.PlanlananBitisTarihi)).getTime();
    const iadeZ = new Date(iadeTarihi).getTime();
    const kiralamaGun = Math.max(1, Math.ceil((iadeZ - bas) / 86400000));
    const gecDakika = (iadeZ - plan) / 60000;
    const gecikmeGun = gecDakika > 59 ? Math.ceil(gecDakika / 1440) : 0;
    const gecikme = gecikmeGun * sayi(secili.GunlukUcret) * 1.5;
    const kullanilan = Math.max(0, Number(iadeKm || 0) - sayi(secili.BaslangicKm));
    const limit = secili.GunlukKmLimiti == null ? null : sayi(secili.GunlukKmLimiti) * kiralamaGun;
    const asan = limit == null ? 0 : Math.max(0, kullanilan - limit);
    const kmUcret = asan * sayi(secili.KmAsimUcreti);
    const eksikYakit = Math.max(0, sayi(secili.BaslangicYakit) - iadeYakit);
    const yakitUcret = eksikYakit * YAKIT_YUZDE_UCRETI;
    // Ay sonu job'u sözleşmeye ceza yazmış olabilir (ödeme almadan): yüksek olan geçerli,
    // tahsil edilecek = toplam ceza − daha önce ödenmiş gecikme cezası (prosedürle aynı kural)
    const mevcutCeza = sayi(secili.GecikmeCezasi);
    const odenmisCeza = sayi(secili.OdenmisCeza);
    const toplamCeza = Math.max(gecikme, mevcutCeza);
    const ekCeza = Math.max(0, toplamCeza - odenmisCeza);
    return { kiralamaGun, gecikmeGun, gecikme, toplamCeza, odenmisCeza, ekCeza, kullanilan, limit, asan, kmUcret, eksikYakit, yakitUcret, toplam: ekCeza + kmUcret + yakitUcret };
  }, [secili, iadeTarihi, iadeKm, iadeYakit]);

  const kartli = yontem === "Kredi Kartı" || yontem === "Banka Kartı";
  const pid = personelId || String(personel.veri?.[0]?.PersonelID ?? "");
  const hazir = !!secili && !!iadeKm && !!pid && (!kartli || /^\d{4}$/.test(kart));

  const iadeAl = async () => {
    if (!secili) return;
    const s = await iade.calistir(() =>
      gonder<IadeSonuc>("/api/iade", {
        sozlesmeId: sayi(secili.SozlesmeID),
        personelId: Number(pid),
        iadeKm: Number(iadeKm),
        iadeYakit,
        iadeTarihi: iadeTarihi || null,
        iadeSubeId: Number(subeId) || null,
        odemeYontemi: yontem,
        kartSonDortHane: kartli ? kart : null,
      }),
    );
    if (s) void liste.yenile();
  };

  const r = iade.veri?.sonuc;

  return (
    <>
      <SayfaBasligi
        baslik="Araç İade"
        aciklama="Kiralama döngüsünü tamamlar. Tek transaction içinde sözleşme atomik olarak kapatılır; gecikme cezası, km aşımı ve yakıt farkı hesaplanıp tahsil edilir, depozito çözülür (müşteri kusurlu açık hasarların hepsi için müşteri payı tahsil edilir: maliyet × kusur oranı, sigortalı hasarda bunun %20'si), araç Müsait'e döner ve 15.000 km bakım eşiği aşıldıysa bakım planlanır."
        nesneler={["kiralama.usp_AracIadeAl", "OUTPUT parametreleri", "UPDLOCK", "SET XACT_ABORT ON", "DepozitoHareket", "Indexed View otomatik güncellenir"]}
      />

      <div className="grid gap-6 xl:grid-cols-[minmax(0,5fr)_minmax(0,7fr)]">
        {/* -------------------------------------------- iade bekleyenler */}
        <Kart
          baslik="İade bekleyen sözleşmeler"
          aciklama={`${liste.veri?.length ?? 0} aktif sözleşme · planlanan bitişe göre`}
        >
          <form
            className="mb-3 flex gap-2"
            onSubmit={(e) => {
              e.preventDefault();
              setAranan(ara);
            }}
          >
            <div className="relative flex-1">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <Girdi className="pl-9" placeholder="Plaka, sözleşme no veya müşteri adı" value={ara} onChange={(e) => setAra(e.target.value)} />
            </div>
            <Buton tur="ikincil" type="submit">
              Ara
            </Buton>
          </form>
          <HataKutusu hata={liste.hata} />
          <Yukleniyor aktif={liste.yukleniyor} />
          <div className="max-h-[40rem] space-y-2 overflow-y-auto pr-1">
            {(liste.veri ?? []).map((s) => {
              const id = sayi(s.SozlesmeID);
              const aktif = id === seciliId;
              const gec = sayi(s.GecikmisMi) === 1;
              return (
                <button
                  key={id}
                  onClick={() => setSeciliId(id)}
                  className={`w-full rounded-xl border px-4 py-3 text-left transition ${
                    aktif ? "border-teal-500 bg-teal-50 ring-2 ring-teal-500/20" : "border-slate-200 bg-white hover:border-slate-300 hover:bg-slate-50"
                  }`}
                >
                  <div className="flex items-center gap-2">
                    <span className="font-mono text-sm font-semibold text-slate-900">{String(s.Plaka)}</span>
                    <span className="truncate text-xs text-slate-500">{String(s.Arac)}</span>
                    <span className="ml-auto">{gec ? <DurumRozeti durum="Gecikmede" /> : <DurumRozeti durum={String(s.Durum)} />}</span>
                  </div>
                  <div className="mt-1 flex items-center gap-2 text-xs text-slate-600">
                    <span className="truncate">{String(s.Musteri)}</span>
                    <span className="text-slate-300">·</span>
                    <span className="font-mono text-[11px] text-slate-400">{String(s.SozlesmeNo)}</span>
                  </div>
                  <div className={`mt-1 text-xs ${gec ? "font-medium text-rose-600" : "text-slate-500"}`}>
                    Planlanan iade: {bicimle(s.PlanlananBitisTarihi)}
                    {sayi(s.AcikHasarSayisi) > 0 && (
                      <span className="ml-2 inline-flex items-center gap-1 text-amber-700">
                        <ShieldAlert className="h-3 w-3" /> {String(s.AcikHasarSayisi)} açık hasar
                      </span>
                    )}
                  </div>
                </button>
              );
            })}
            {liste.veri && liste.veri.length === 0 && <p className="py-8 text-center text-sm text-slate-500">İade bekleyen sözleşme yok.</p>}
          </div>
        </Kart>

        {/* -------------------------------------------- iade formu */}
        <div className="space-y-6">
          {!secili ? (
            <Kart>
              <div className="flex flex-col items-center py-16 text-center">
                <div className="rounded-2xl bg-teal-50 p-4 text-teal-700">
                  <Undo2 className="h-7 w-7" />
                </div>
                <div className="mt-4 text-sm font-medium text-slate-900">Bir sözleşme seçin</div>
                <p className="mt-1 max-w-sm text-sm text-slate-500">
                  Soldaki listeden iade alınacak sözleşmeyi seçtiğinizde kilometre, yakıt ve ödeme bilgilerini girebilirsiniz.
                </p>
              </div>
            </Kart>
          ) : (
            <Kart
              baslik={
                <span className="flex items-center gap-2">
                  <span className="font-mono">{String(secili.Plaka)}</span>
                  <span className="font-normal text-slate-500">{String(secili.Arac)}</span>
                </span>
              }
              aciklama={
                <>
                  <Link href={`/musteriler/${String(secili.MusteriID)}`} className="text-teal-700 hover:underline">
                    {String(secili.Musteri)}
                  </Link>{" "}
                  · {String(secili.SozlesmeNo)} · {String(secili.KategoriAdi)}
                </>
              }
            >
              <div className="mb-5 grid grid-cols-2 gap-3 text-xs sm:grid-cols-4">
                <Bilgi etiket="Başlangıç" deger={bicimle(secili.BaslangicTarihi)} />
                <Bilgi etiket="Planlanan iade" deger={bicimle(secili.PlanlananBitisTarihi)} vurgu={sayi(secili.GecikmisMi) === 1} />
                <Bilgi etiket="Başlangıç km / yakıt" deger={`${sayi(secili.BaslangicKm).toLocaleString("tr-TR")} km · %${String(secili.BaslangicYakit)}`} />
                <Bilgi etiket="Bloke depozito" deger={para(secili.BlokeDepozito)} />
              </div>

              <div className="grid gap-4 sm:grid-cols-2">
                <Alan etiket="İade kilometresi" aciklama={`En az ${sayi(secili.BaslangicKm).toLocaleString("tr-TR")} km`}>
                  <Girdi type="number" min={sayi(secili.BaslangicKm)} value={iadeKm} onChange={(e) => setIadeKm(e.target.value)} />
                </Alan>
                <Alan etiket={`İade yakıt seviyesi: %${iadeYakit}`} aciklama={`Başlangıçta %${String(secili.BaslangicYakit)}`}>
                  <input
                    type="range"
                    min={0}
                    max={100}
                    step={5}
                    value={iadeYakit}
                    onChange={(e) => setIadeYakit(Number(e.target.value))}
                    className="mt-2 w-full accent-teal-600"
                  />
                </Alan>
                <Alan etiket="İade zamanı">
                  <Girdi type="datetime-local" value={iadeTarihi} onChange={(e) => setIadeTarihi(e.target.value)} />
                </Alan>
                <Alan etiket="İade şubesi">
                  <Secim
                    value={subeId}
                    onChange={(e) => {
                      setSubeId(e.target.value);
                      setPersonelId("");
                    }}
                  >
                    {(subeler.veri ?? []).map((s) => (
                      <option key={String(s.SubeID)} value={String(s.SubeID)}>
                        {String(s.SubeAdi)}
                      </option>
                    ))}
                  </Secim>
                </Alan>
                <Alan etiket="Teslim alan personel">
                  <Secim value={pid} onChange={(e) => setPersonelId(e.target.value)}>
                    {(personel.veri ?? []).map((p) => (
                      <option key={String(p.PersonelID)} value={String(p.PersonelID)}>
                        {String(p.AdSoyad)} — {String(p.Unvan)}
                      </option>
                    ))}
                  </Secim>
                </Alan>
                <div className="grid grid-cols-[minmax(0,1fr)_6rem] gap-2">
                  <Alan etiket="Ek tahsilat ödeme yöntemi">
                    <Secim value={yontem} onChange={(e) => setYontem(e.target.value)}>
                      {YONTEMLER.map((y) => (
                        <option key={y}>{y}</option>
                      ))}
                    </Secim>
                  </Alan>
                  <Alan etiket="Kart son 4">
                    <Girdi value={kartli ? kart : ""} disabled={!kartli} maxLength={4} onChange={(e) => setKart(e.target.value.replace(/\D/g, ""))} />
                  </Alan>
                </div>
              </div>

              {onHesap && (
                <div className="mt-5 rounded-xl border border-slate-200 bg-slate-50 p-4">
                  <div className="mb-3 text-xs font-medium text-slate-500">Ön hesap (kesin tutarı prosedür hesaplar)</div>
                  <div className="grid gap-3 sm:grid-cols-3">
                    <Kalem
                      ikon={<AlarmClock className="h-4 w-4" />}
                      baslik="Gecikme"
                      alt={
                        onHesap.toplamCeza > 0
                          ? `${onHesap.gecikmeGun ? `${onHesap.gecikmeGun} gün × günlük ücret × 1,50` : "Ay sonu kontrolünün yazdığı ceza"}${
                              onHesap.odenmisCeza > 0 ? ` · ${para(onHesap.odenmisCeza)} önceden ödendi` : ""
                            }`
                          : "Zamanında (59 dk tolerans)"
                      }
                      tutar={onHesap.ekCeza}
                    />
                    <Kalem
                      ikon={<Gauge className="h-4 w-4" />}
                      baslik="Km aşımı"
                      alt={
                        onHesap.limit == null
                          ? `${onHesap.kullanilan.toLocaleString("tr-TR")} km · sınırsız`
                          : `${onHesap.kullanilan.toLocaleString("tr-TR")} / ${onHesap.limit.toLocaleString("tr-TR")} km`
                      }
                      tutar={onHesap.kmUcret}
                    />
                    <Kalem
                      ikon={<Fuel className="h-4 w-4" />}
                      baslik="Yakıt farkı"
                      alt={onHesap.eksikYakit ? `%${onHesap.eksikYakit} eksik × ${para(YAKIT_YUZDE_UCRETI)}` : "Eksik yok"}
                      tutar={onHesap.yakitUcret}
                    />
                  </div>
                  <div className="mt-3 flex items-center justify-between border-t border-slate-200 pt-3 text-sm">
                    <span className="text-slate-600">Tahmini ek tahsilat</span>
                    <span className="text-lg font-semibold tabular-nums text-slate-900">{para(onHesap.toplam)}</span>
                  </div>
                </div>
              )}

              <div className="mt-5 flex items-center justify-end gap-3">
                <Buton disabled={!hazir || iade.calisiyor} onClick={() => void iadeAl()}>
                  <Undo2 className="h-4 w-4" /> {iade.calisiyor ? "İade alınıyor…" : "İade al ve sözleşmeyi kapat"}
                </Buton>
              </div>
              <HataKutusu hata={iade.hata} />
            </Kart>
          )}

          {r && (
            <Kart
              baslik={
                <span className="flex items-center gap-2 text-emerald-700">
                  <CheckCircle2 className="h-5 w-5" /> İade tamamlandı — {String(r.SozlesmeNo)}
                </span>
              }
              aciklama={`Araç yeni durumu: ${String(r.AracYeniDurum)}${sayi(r.BakimPlanlandi) ? " (periyodik bakım planlandı)" : ""} · deneme sayısı ${String(r.DenemeSayisi)}`}
            >
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
                <Bilgi etiket="Kiralama günü" deger={String(r.KiralamaGun)} />
                <Bilgi etiket="Kullanılan km" deger={`${sayi(r.KullanilanKm).toLocaleString("tr-TR")} km`} />
                <Bilgi etiket="Gecikme" deger={sayi(r.GecikmeGun) ? `${String(r.GecikmeGun)} gün × ${String(r.GecikmeCarpani)}` : "Yok"} />
                <Bilgi etiket="Gecikme cezası (toplam)" deger={para(r.GecikmeCezasi)} />
                <Bilgi etiket="Önceden ödenen ceza" deger={para(r.DahaOnceOdenenCeza)} />
                <Bilgi etiket="Şimdi tahsil edilen ceza" deger={para(r.TahsilEdilenCeza)} />
                <Bilgi etiket="Km aşım ücreti" deger={para(r.KmAsimUcreti)} />
                <Bilgi etiket="Yakıt ücreti" deger={para(r.YakitUcreti)} />
                <Bilgi etiket="Depozitodan hasar tahsili" deger={para(r.DepozitodanHasarTahsil)} />
                <Bilgi etiket="İade edilen depozito" deger={para(r.IadeEdilenDepozito)} />
              </div>
              <div className="mt-4">
                <BilgiKutusu tur="basari">
                  OUTPUT parametreleri: <b>@EkTahsilat = {para(iade.veri?.ciktilar.EkTahsilat)}</b>, <b>@IadeEdilenDepozito = {para(iade.veri?.ciktilar.IadeEdilenDepozito)}</b>
                </BilgiKutusu>
              </div>
              <SqlKutusu sonuc={iade.sonuc} acik />
            </Kart>
          )}
        </div>
      </div>
    </>
  );
}

function Bilgi({ etiket, deger, vurgu }: { etiket: string; deger: string; vurgu?: boolean }) {
  return (
    <div className="rounded-lg border border-slate-200 bg-white px-3 py-2">
      <div className="text-[11px] text-slate-500">{etiket}</div>
      <div className={`mt-0.5 text-sm font-medium tabular-nums ${vurgu ? "text-rose-600" : "text-slate-900"}`}>{deger}</div>
    </div>
  );
}

function Kalem({ ikon, baslik, alt, tutar }: { ikon: ReactNode; baslik: string; alt: string; tutar: number }) {
  return (
    <div className="rounded-lg border border-slate-200 bg-white p-3">
      <div className="flex items-center gap-2 text-xs font-medium text-slate-600">
        <span className="text-slate-400">{ikon}</span>
        {baslik}
      </div>
      <div className="mt-1 text-base font-semibold tabular-nums text-slate-900">{para(tutar)}</div>
      <div className="mt-0.5 text-[11px] text-slate-500">{alt}</div>
    </div>
  );
}
