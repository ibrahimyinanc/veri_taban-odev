"use client";

import Link from "next/link";
import { AlarmClock, Banknote, CalendarRange, Car, FileText, RefreshCw, ShieldAlert, Users } from "lucide-react";
import { useVeri, type Satir } from "@/lib/api";
import { bicimle, para } from "@/lib/bicim";
import { AlanGrafik, CubukGrafik, HalkaGrafik } from "@/components/grafik";
import { Buton, Gosterge, HataKutusu, Kart, SayfaBasligi, SqlKutusu, Tablo, Yukleniyor } from "@/components/ui";

type Panel = {
  aracDurum: Satir[];
  ozet: Satir | null;
  sonIslemler: Satir[];
  nesneler: Satir[];
  aylikCiro: Satir[];
  subeCiro: Satir[];
};

const AYLAR = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"];

/** Araç durumları sabit renk sırası: renk duruma bağlıdır, sıralamaya değil */
const DURUM_SIRASI = ["Müsait", "Kirada", "Rezerve", "Bakımda", "Transferde", "Hizmet Dışı"];

const tamSayi = (d: number) => d.toLocaleString("tr-TR");
const paraKisa = (d: number) => para(d);

export default function PanelSayfasi() {
  const { sonuc, veri, hata, yukleniyor, yenile } = useVeri<Panel>("/api/dashboard");
  const o = veri?.ozet ?? {};
  const toplamArac = (veri?.aracDurum ?? []).reduce((t, s) => t + Number(s.Adet ?? 0), 0);

  const aylik = (veri?.aylikCiro ?? []).map((s) => ({
    Ay: `${AYLAR[Number(s.Ay) - 1]} ${String(s.Yil).slice(2)}`,
    Ciro: Number(s.Ciro),
    Sozlesme: Number(s.SozlesmeSayisi),
  }));
  const subeler = (veri?.subeCiro ?? []).map((s) => ({ Sube: String(s.SubeAdi), Ciro: Number(s.Ciro) }));
  const durumlar = (veri?.aracDurum ?? []).map((s) => ({ ad: String(s.Durum), deger: Number(s.Adet) }));

  return (
    <>
      <SayfaBasligi
        baslik="Panel"
        aciklama="Filo ve kiralama durumunun özeti. Ciro grafikleri Indexed View (kiralama.vSubeCiroOzeti) üzerinden NOEXPAND ipucuyla, toplamlar yeniden hesaplanmadan okunur."
        nesneler={["kiralama.vSubeCiroOzeti WITH (NOEXPAND)", "denetim.IslemLog", "sys.objects"]}
        sag={
          <Buton tur="ikincil" onClick={() => void yenile()} disabled={yukleniyor}>
            <RefreshCw className={`h-4 w-4 ${yukleniyor ? "animate-spin" : ""}`} /> Yenile
          </Buton>
        }
      />

      <HataKutusu hata={hata} />
      <Yukleniyor aktif={yukleniyor && !veri} />

      <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
        <Gosterge etiket="Bu ayın cirosu" deger={para(o.BuAyCiro)} ipucu="Indexed View" ikon={<Banknote className="h-4 w-4" />} />
        <Gosterge etiket="Aktif sözleşme" deger={bicimle(o.AktifSozlesme)} ikon={<FileText className="h-4 w-4" />} />
        <Gosterge
          etiket="Gecikmiş iade"
          deger={bicimle(o.GecikmisIade)}
          vurgu={Number(o.GecikmisIade) > 0}
          ipucu={Number(o.GecikmisIade) > 0 ? "Araç İade sayfasından kapatılabilir" : undefined}
          ikon={<AlarmClock className="h-4 w-4" />}
        />
        <Gosterge etiket="Gelecek rezervasyon" deger={bicimle(o.GelecekRezervasyon)} ikon={<CalendarRange className="h-4 w-4" />} />
        <Gosterge etiket="Açık hasar dosyası" deger={bicimle(o.AcikHasar)} ikon={<ShieldAlert className="h-4 w-4" />} />
        <Gosterge etiket="Müşteri" deger={bicimle(o.MusteriSayisi)} ikon={<Users className="h-4 w-4" />} />
        <Gosterge etiket="Araç" deger={bicimle(o.AracSayisi)} ikon={<Car className="h-4 w-4" />} />
        <Gosterge
          etiket="Kullanım oranı"
          deger={toplamArac ? `%${Math.round(((durumlar.find((d) => d.ad === "Kirada")?.deger ?? 0) / toplamArac) * 100)}` : "—"}
          ipucu="Kiradaki araç / toplam filo"
          ikon={<Car className="h-4 w-4" />}
        />
      </div>

      <div className="mt-6 grid gap-6 xl:grid-cols-3">
        <Kart className="xl:col-span-2" baslik="Aylık ciro" aciklama="Son 12 ay · tüm şubeler · Indexed View">
          <AlanGrafik veri={aylik} x="Ay" y="Ciro" ad="Ciro" bicim={paraKisa} yukseklik={280} />
        </Kart>

        <Kart baslik="Filo durumu" aciklama="filo.Arac.Durum">
          <HalkaGrafik
            veri={durumlar}
            bicim={tamSayi}
            renkSirasi={(ad, i) => {
              const s = DURUM_SIRASI.indexOf(ad);
              return s >= 0 ? s : 6 + (i % 2);
            }}
            yukseklik={200}
            merkez={
              <>
                <div className="text-2xl font-semibold tabular-nums text-slate-900">{tamSayi(toplamArac)}</div>
                <div className="text-[11px] text-slate-500">araç</div>
              </>
            }
          />
        </Kart>
      </div>

      <div className="mt-6 grid gap-6 xl:grid-cols-3">
        <Kart baslik="Şube cirosu" aciklama={`${new Date().getFullYear()} yılı · Indexed View`}>
          <CubukGrafik
            veri={subeler}
            x="Sube"
            seriler={[{ anahtar: "Ciro", ad: "Ciro", renkSirasi: 0 }]}
            bicim={paraKisa}
            yatay
            yukseklik={Math.max(220, subeler.length * 30)}
            etiketGenisligi={140}
          />
        </Kart>

        <Kart className="xl:col-span-2" baslik="Veritabanı nesneleri" aciklama="5 şema: filo, kiralama, fiyatlandirma, hasar, denetim">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            {(veri?.nesneler ?? []).map((s) => (
              <div key={String(s.NesneTuru)} className="rounded-xl border border-slate-200 bg-slate-50 px-3 py-3">
                <div className="text-[11px] text-slate-500">{String(s.NesneTuru)}</div>
                <div className="mt-0.5 text-xl font-semibold tabular-nums text-slate-900">{bicimle(s.Adet)}</div>
              </div>
            ))}
          </div>
          <div className="mt-4 flex flex-wrap gap-2 text-xs">
            <Link href="/kiralama" className="rounded-lg bg-teal-50 px-3 py-1.5 font-medium text-teal-700 hover:bg-teal-100">
              Yeni kiralama →
            </Link>
            <Link href="/iade" className="rounded-lg bg-teal-50 px-3 py-1.5 font-medium text-teal-700 hover:bg-teal-100">
              Araç iade al →
            </Link>
            <Link href="/musteriler" className="rounded-lg bg-teal-50 px-3 py-1.5 font-medium text-teal-700 hover:bg-teal-100">
              Müşteriler →
            </Link>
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
