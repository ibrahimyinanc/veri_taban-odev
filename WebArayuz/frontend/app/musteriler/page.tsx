"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ChevronLeft, ChevronRight, Search } from "lucide-react";
import { sorguDizesi, useVeri } from "@/lib/api";
import { bicimle, para } from "@/lib/bicim";
import { Alan, Avatar, Buton, Girdi, HataKutusu, Kart, SayfaBasligi, Secim, SqlKutusu, Yukleniyor } from "@/components/ui";

export default function MusterilerSayfasi() {
  const router = useRouter();
  const [ara, setAra] = useState("");
  const [filtre, setFiltre] = useState({ ara: "", tip: "", sirala: "harcama", sayfa: 1 });
  const liste = useVeri(`/api/musteri${sorguDizesi(filtre)}`);
  const toplam = Number(liste.veri?.[0]?.ToplamKayit ?? 0);
  const sayfaSayisi = Math.max(1, Math.ceil(toplam / 25));

  return (
    <>
      <SayfaBasligi
        baslik="Müşteriler"
        aciklama="Sayfalı müşteri listesi (OFFSET / FETCH, toplam kayıt COUNT(*) OVER ile tek sorguda). Bir müşteriye tıklayınca tek istekte 8 sonuç kümesi döndüren detay sorgusu çalışır."
        nesneler={["OFFSET … FETCH NEXT", "COUNT(*) OVER ()", "OUTER APPLY", "QueryMultiple (8 sonuç kümesi)"]}
      />

      <Kart>
        <form
          className="mb-4 grid gap-3 sm:grid-cols-[minmax(0,1fr)_10rem_12rem_auto]"
          onSubmit={(e) => {
            e.preventDefault();
            setFiltre((f) => ({ ...f, ara, sayfa: 1 }));
          }}
        >
          <Alan etiket="Ara">
            <div className="relative">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <Girdi className="pl-9" placeholder="Ad, soyad, e-posta, firma veya müşteri no" value={ara} onChange={(e) => setAra(e.target.value)} />
            </div>
          </Alan>
          <Alan etiket="Müşteri tipi">
            <Secim value={filtre.tip} onChange={(e) => setFiltre((f) => ({ ...f, tip: e.target.value, sayfa: 1 }))}>
              <option value="">Tümü</option>
              <option>Bireysel</option>
              <option>Kurumsal</option>
            </Secim>
          </Alan>
          <Alan etiket="Sıralama">
            <Secim value={filtre.sirala} onChange={(e) => setFiltre((f) => ({ ...f, sirala: e.target.value, sayfa: 1 }))}>
              <option value="harcama">Toplam harcama</option>
              <option value="sadakat">Sadakat puanı</option>
              <option value="son">Son kiralama</option>
              <option value="no">Müşteri no</option>
            </Secim>
          </Alan>
          <div className="flex items-end">
            <Buton type="submit" className="w-full">
              Ara
            </Buton>
          </div>
        </form>

        <HataKutusu hata={liste.hata} />
        <Yukleniyor aktif={liste.yukleniyor} />

        <div className="overflow-auto rounded-xl border border-slate-200">
          <table className="min-w-full text-left text-sm">
            <thead className="bg-slate-50 text-xs text-slate-500">
              <tr>
                <th className="px-4 py-2.5 font-medium">Müşteri</th>
                <th className="px-4 py-2.5 font-medium">Tip</th>
                <th className="px-4 py-2.5 font-medium">Şehir</th>
                <th className="px-4 py-2.5 text-right font-medium">Sözleşme</th>
                <th className="px-4 py-2.5 text-right font-medium">Toplam harcama</th>
                <th className="px-4 py-2.5 text-right font-medium">Sadakat</th>
                <th className="px-4 py-2.5 font-medium">Son kiralama</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {(liste.veri ?? []).map((m) => (
                <tr
                  key={String(m.MusteriID)}
                  onClick={() => router.push(`/musteriler/${String(m.MusteriID)}`)}
                  className="cursor-pointer transition-colors hover:bg-slate-50"
                >
                  <td className="px-4 py-2.5">
                    <div className="flex items-center gap-3">
                      <Avatar ad={String(m.AdSoyad)} />
                      <div className="min-w-0">
                        <div className="flex items-center gap-2 font-medium text-slate-900">
                          {String(m.AdSoyad)}
                          {Number(m.KaraListedeMi) === 1 && (
                            <span className="rounded bg-rose-50 px-1.5 py-0.5 text-[10px] font-medium text-rose-700">Kara liste</span>
                          )}
                        </div>
                        <div className="truncate text-xs text-slate-500">{m.FirmaUnvani ? String(m.FirmaUnvani) : String(m.Eposta)}</div>
                      </div>
                    </div>
                  </td>
                  <td className="px-4 py-2.5 text-slate-600">{String(m.MusteriTipi)}</td>
                  <td className="px-4 py-2.5 text-slate-600">{String(m.Sehir)}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums text-slate-700">{bicimle(m.SozlesmeSayisi)}</td>
                  <td className="px-4 py-2.5 text-right font-medium tabular-nums text-slate-900">{para(m.ToplamHarcama)}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums text-slate-700">{bicimle(m.SadakatPuani)}</td>
                  <td className="px-4 py-2.5 text-slate-600">{bicimle(m.SonKiralama)}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {liste.veri && liste.veri.length === 0 && <p className="py-8 text-center text-sm text-slate-500">Müşteri bulunamadı.</p>}
        </div>

        <div className="mt-4 flex items-center justify-between text-sm text-slate-600">
          <span>
            {toplam.toLocaleString("tr-TR")} müşteri · sayfa {filtre.sayfa} / {sayfaSayisi}
          </span>
          <div className="flex gap-2">
            <Buton tur="ikincil" disabled={filtre.sayfa <= 1} onClick={() => setFiltre((f) => ({ ...f, sayfa: f.sayfa - 1 }))}>
              <ChevronLeft className="h-4 w-4" /> Önceki
            </Buton>
            <Buton tur="ikincil" disabled={filtre.sayfa >= sayfaSayisi} onClick={() => setFiltre((f) => ({ ...f, sayfa: f.sayfa + 1 }))}>
              Sonraki <ChevronRight className="h-4 w-4" />
            </Buton>
          </div>
        </div>
        <SqlKutusu sonuc={liste.sonuc} />
      </Kart>
    </>
  );
}
