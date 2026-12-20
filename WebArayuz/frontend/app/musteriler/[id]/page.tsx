"use client";

import { useState } from "react";
import Link from "next/link";
import { useParams } from "next/navigation";
import { AlarmClock, ArrowLeft, Banknote, Car, FileText, Gauge, KeyRound, Mail, MapPin, Phone, ShieldAlert, Star } from "lucide-react";
import { useVeri, type Satir } from "@/lib/api";
import { bicimle, para } from "@/lib/bicim";
import { CubukGrafik, HalkaGrafik } from "@/components/grafik";
import { Avatar, Gosterge, HataKutusu, Kart, Sekmeler, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

type Detay = {
  profil: Satir;
  ozet: Satir | null;
  aylik: Satir[];
  kategoriler: Satir[];
  sozlesmeler: Satir[];
  odemeler: Satir[];
  hasarlar: Satir[];
  cezalar: Satir[];
};

type Sekme = "sozlesme" | "odeme" | "hasar" | "ceza";
const AYLAR = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"];

export default function MusteriDetaySayfasi() {
  const { id } = useParams<{ id: string }>();
  const { sonuc, veri, hata, yukleniyor } = useVeri<Detay>(`/api/musteri/${id}`);
  const [sekme, setSekme] = useState<Sekme>("sozlesme");

  const p = veri?.profil ?? {};
  const o = veri?.ozet ?? {};
  const kurumsal = p.MusteriTipi === "Kurumsal";
  const adSoyad = `${String(p.Ad ?? "")} ${String(p.Soyad ?? "")}`.trim();

  // Son 12 ay: veri olmayan aylar 0 ile doldurulur
  const aylik = (() => {
    const harita = new Map((veri?.aylik ?? []).map((a) => [String(a.Ay).slice(0, 7), Number(a.Harcama)]));
    const bugun = new Date();
    return Array.from({ length: 12 }, (_, i) => {
      const d = new Date(bugun.getFullYear(), bugun.getMonth() - 11 + i, 1);
      const anahtar = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
      return { Ay: `${AYLAR[d.getMonth()]} ${String(d.getFullYear()).slice(2)}`, Harcama: harita.get(anahtar) ?? 0 };
    });
  })();
  const kategoriler = (veri?.kategoriler ?? []).map((k) => ({ ad: String(k.KategoriAdi), deger: Number(k.Adet) }));

  return (
    <>
      <Link href="/musteriler" className="mb-4 inline-flex items-center gap-1.5 text-sm text-slate-500 hover:text-slate-900">
        <ArrowLeft className="h-4 w-4" /> Müşteriler
      </Link>

      <HataKutusu hata={hata} />
      <Yukleniyor aktif={yukleniyor && !veri} />

      {veri && (
        <>
          {/* -------------------------------------------- profil başlığı */}
          <div className="mb-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-kart">
            <div className="flex flex-wrap items-start gap-4">
              <Avatar ad={adSoyad} buyuk />
              <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-center gap-2">
                  <h1 className="text-2xl font-semibold tracking-tight text-slate-900">{adSoyad}</h1>
                  <span className="rounded-md bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-600">{String(p.MusteriTipi)}</span>
                  <span className="text-xs text-slate-400">#{String(p.MusteriID)}</span>
                  {Number(p.KaraListedeMi) === 1 && (
                    <span className="rounded-md bg-rose-50 px-2 py-0.5 text-xs font-medium text-rose-700 ring-1 ring-inset ring-rose-600/20">
                      Kara liste: {String(p.KaraListeNedeni)}
                    </span>
                  )}
                </div>
                {kurumsal && (
                  <div className="mt-0.5 text-sm text-slate-600">
                    {String(p.FirmaUnvani)} · {String(p.Sektor ?? "—")} · Yetkili: {String(p.YetkiliAdSoyad)}
                  </div>
                )}
                <div className="mt-3 flex flex-wrap gap-x-5 gap-y-1.5 text-sm text-slate-600">
                  <span className="inline-flex items-center gap-1.5"><Mail className="h-4 w-4 text-slate-400" />{String(p.Eposta)}</span>
                  <span className="inline-flex items-center gap-1.5"><Phone className="h-4 w-4 text-slate-400" />{String(p.Telefon)}</span>
                  <span className="inline-flex items-center gap-1.5"><MapPin className="h-4 w-4 text-slate-400" />{String(p.Sehir)}</span>
                  <span className="inline-flex items-center gap-1.5"><Star className="h-4 w-4 text-amber-500" />{bicimle(p.SadakatPuani)} sadakat puanı</span>
                </div>
              </div>
              {Number(p.KaraListedeMi) !== 1 && (
                <Link
                  href="/kiralama"
                  className="inline-flex items-center gap-1.5 rounded-lg bg-teal-600 px-3.5 py-2 text-sm font-medium text-white shadow-sm hover:bg-teal-700"
                >
                  <KeyRound className="h-4 w-4" /> Yeni kiralama
                </Link>
              )}
            </div>

            <dl className="mt-5 grid grid-cols-2 gap-x-6 gap-y-3 border-t border-slate-100 pt-4 text-sm sm:grid-cols-3 lg:grid-cols-6">
              <Tanim etiket="Kimlik" deger={p.TCKimlikNo ? `TC ${String(p.TCKimlikNo)}` : `Pasaport ${String(p.PasaportNo)}`} />
              <Tanim etiket="Uyruk" deger={String(p.Uyruk)} />
              <Tanim etiket="Yaş" deger={bicimle(p.Yas)} />
              <Tanim etiket="Ehliyet" deger={`${String(p.EhliyetSinifi)} · ${bicimle(p.EhliyetYili)} yıl`} />
              <Tanim etiket="Kayıt tarihi" deger={bicimle(p.KayitTarihi)} />
              {kurumsal ? (
                <Tanim etiket="İndirim / kredi limiti" deger={`%${bicimle(p.IndirimOrani)} · ${para(p.KrediLimiti)}`} />
              ) : (
                <Tanim etiket="Adres" deger={String(p.Adres ?? "—")} />
              )}
            </dl>
          </div>

          {/* -------------------------------------------- göstergeler */}
          <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-6">
            <Gosterge etiket="Sözleşme" deger={bicimle(o.SozlesmeSayisi)} ikon={<FileText className="h-4 w-4" />} />
            <Gosterge etiket="Toplam harcama" deger={para(o.ToplamHarcama)} ikon={<Banknote className="h-4 w-4" />} />
            <Gosterge etiket="Ortalama sözleşme" deger={para(o.OrtalamaSozlesme)} ipucu={`ort. ${bicimle(o.OrtalamaGun)} gün`} ikon={<Car className="h-4 w-4" />} />
            <Gosterge etiket="Toplam km" deger={`${Number(o.ToplamKm ?? 0).toLocaleString("tr-TR")}`} ikon={<Gauge className="h-4 w-4" />} />
            <Gosterge
              etiket="Geç iade"
              deger={bicimle(o.GecikmeSayisi)}
              ipucu={Number(o.ToplamGecikmeCezasi) > 0 ? `${para(o.ToplamGecikmeCezasi)} ceza` : undefined}
              vurgu={Number(o.GecikmeSayisi) > 0}
              ikon={<AlarmClock className="h-4 w-4" />}
            />
            <Gosterge
              etiket="Hasar / trafik cezası"
              deger={`${bicimle(o.HasarSayisi)} / ${bicimle(o.TrafikCezasiSayisi)}`}
              vurgu={Number(o.HasarSayisi) > 0}
              ikon={<ShieldAlert className="h-4 w-4" />}
            />
          </div>

          {/* -------------------------------------------- grafikler */}
          <div className="mt-6 grid gap-6 xl:grid-cols-3">
            <Kart className="xl:col-span-2" baslik="Aylık harcama" aciklama="Son 12 ay · DATETRUNC(MONTH, …)">
              <CubukGrafik veri={aylik} x="Ay" seriler={[{ anahtar: "Harcama", ad: "Harcama", renkSirasi: 0 }]} bicim={para} yukseklik={240} />
            </Kart>
            <Kart baslik="Kategori tercihleri" aciklama="Kiralanan araç kategorileri">
              <HalkaGrafik
                veri={kategoriler.slice(0, 6)}
                bicim={(d) => `${d} kez`}
                renkSirasi={(_, i) => i}
                yukseklik={180}
              />
            </Kart>
          </div>

          {/* -------------------------------------------- geçmiş */}
          <Kart className="mt-6">
            <Sekmeler<Sekme>
              secili={sekme}
              degistir={setSekme}
              sekmeler={[
                { anahtar: "sozlesme", etiket: `Sözleşmeler (${veri.sozlesmeler.length})` },
                { anahtar: "odeme", etiket: `Ödemeler (${veri.odemeler.length})` },
                { anahtar: "hasar", etiket: `Hasarlar (${veri.hasarlar.length})` },
                { anahtar: "ceza", etiket: `Trafik cezaları (${veri.cezalar.length})` },
              ]}
            />
            {sekme === "sozlesme" && (
              <Tablo
                satirlar={veri.sozlesmeler}
                satirSonu={(s) =>
                  s.Durum === "Aktif" || s.Durum === "Gecikmede" ? (
                    <Link href={`/iade?sozlesme=${String(s.SozlesmeID)}`} className="text-xs font-medium text-teal-700 hover:underline">
                      İade al →
                    </Link>
                  ) : null
                }
              />
            )}
            {sekme === "odeme" && <Tablo satirlar={veri.odemeler} />}
            {sekme === "hasar" && <Tablo satirlar={veri.hasarlar} bos="Hasar kaydı yok." />}
            {sekme === "ceza" && <Tablo satirlar={veri.cezalar} bos="Trafik cezası yok." />}
          </Kart>

          <SqlKutusu sonuc={sonuc} />
        </>
      )}
    </>
  );
}

function Tanim({ etiket, deger }: { etiket: string; deger: string }) {
  return (
    <div className="min-w-0">
      <dt className="text-[11px] text-slate-500">{etiket}</dt>
      <dd className="mt-0.5 truncate font-medium text-slate-900" title={deger}>
        {deger}
      </dd>
    </div>
  );
}
