"use client";

import { useState } from "react";
import { api, sorguDizesi, useIslem, useVeri, type Satir } from "@/lib/api";
import { gunEkle, yerelGirdi } from "@/lib/bicim";
import {
  Alan, BilgiKutusu, Buton, Girdi, HataKutusu, Kart, SayfaBasligi, Secim, Sekmeler, SqlKutusu, Tablo, Yukleniyor,
} from "@/components/ui";

type Sekme = "view" | "itvf" | "json";

export default function AraclarSayfasi() {
  const [sekme, setSekme] = useState<Sekme>("view");
  const subeler = useVeri("/api/subeler");
  const kategoriler = useVeri("/api/kategoriler");

  return (
    <>
      <SayfaBasligi
        baslik="Araçlar"
        aciklama="Aynı soruya üç farklı SQL nesnesiyle cevap: anlık müsaitlik için standart view, tarih aralığına göre müsaitlik ve dinamik fiyat için Inline Table-Valued Function, donanım araması için JSON indeksi."
        nesneler={["filo.vMusaitAraclar", "filo.fn_SubeMusaitAraclar()", "fiyatlandirma.fn_DinamikFiyatCarpani()", "JSON_VALUE + JSON Index"]}
      />
      <Sekmeler<Sekme>
        secili={sekme}
        degistir={setSekme}
        sekmeler={[
          { anahtar: "view", etiket: "Şu an müsait (View)" },
          { anahtar: "itvf", etiket: "Tarih aralığına göre (iTVF)" },
          { anahtar: "json", etiket: "Donanım araması (JSON)" },
        ]}
      />
      {sekme === "view" && <ViewSekmesi subeler={subeler.veri} kategoriler={kategoriler.veri} />}
      {sekme === "itvf" && <ItvfSekmesi subeler={subeler.veri} kategoriler={kategoriler.veri} />}
      {sekme === "json" && <JsonSekmesi />}
    </>
  );
}

type Listeler = { subeler?: Satir[]; kategoriler?: Satir[] };

function SubeSecenekleri({ subeler, tumu }: { subeler?: Satir[]; tumu?: boolean }) {
  return (
    <>
      {tumu && <option value="">Tüm şubeler</option>}
      {(subeler ?? []).map((s) => (
        <option key={String(s.SubeID)} value={String(s.SubeID)}>
          {String(s.SubeAdi)}
        </option>
      ))}
    </>
  );
}

function KategoriSecenekleri({ kategoriler }: { kategoriler?: Satir[] }) {
  return (
    <>
      <option value="">Tüm kategoriler</option>
      {(kategoriler ?? []).map((k) => (
        <option key={String(k.KategoriID)} value={String(k.KategoriID)}>
          {String(k.KategoriAdi)}
        </option>
      ))}
    </>
  );
}

function ViewSekmesi({ subeler, kategoriler }: Listeler) {
  const [subeId, setSubeId] = useState("");
  const [kategoriId, setKategoriId] = useState("");
  const { sonuc, veri, hata, yukleniyor } = useVeri(`/api/araclar/musait${sorguDizesi({ subeId, kategoriId })}`);

  return (
    <Kart
      baslik="filo.vMusaitAraclar"
      aciklama="Durumu 'Müsait' olan, aktif şubedeki araçlar; marka, model, kategori ve liste fiyatıyla birleştirilmiş standart view."
      sag={<span className="text-xs text-slate-500">{veri?.length ?? 0} araç</span>}
    >
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Alan etiket="Şube">
          <Secim value={subeId} onChange={(e) => setSubeId(e.target.value)}>
            <SubeSecenekleri subeler={subeler} tumu />
          </Secim>
        </Alan>
        <Alan etiket="Kategori">
          <Secim value={kategoriId} onChange={(e) => setKategoriId(e.target.value)}>
            <KategoriSecenekleri kategoriler={kategoriler} />
          </Secim>
        </Alan>
      </div>
      <HataKutusu hata={hata} />
      <Yukleniyor aktif={yukleniyor} />
      <Tablo satirlar={veri} />
      <SqlKutusu sonuc={sonuc} />
    </Kart>
  );
}

function ItvfSekmesi({ subeler, kategoriler }: Listeler) {
  const [subeId, setSubeId] = useState("1");
  const [kategoriId, setKategoriId] = useState("");
  const [alis, setAlis] = useState(yerelGirdi(gunEkle(7)));
  const [iade, setIade] = useState(yerelGirdi(gunEkle(10)));
  const islem = useIslem();

  const sorgula = () =>
    islem.calistir(() => api(`/api/araclar/musait-tarih${sorguDizesi({ subeId, alis, iade, kategoriId })}`));

  return (
    <Kart
      baslik="filo.fn_SubeMusaitAraclar(@SubeID, @Alis, @Iade, @KategoriID)"
      aciklama="Tarih aralığında rezervasyon, sözleşme veya bakım çakışması olmayan araçlar (NOT EXISTS). Her satırın fiyatı, iTVF içinden çağrılan inline scalar UDF ile hesaplanır."
    >
      <div className="mb-4 grid gap-3 sm:grid-cols-5">
        <Alan etiket="Şube">
          <Secim value={subeId} onChange={(e) => setSubeId(e.target.value)}>
            <SubeSecenekleri subeler={subeler} />
          </Secim>
        </Alan>
        <Alan etiket="Alış">
          <Girdi type="datetime-local" value={alis} onChange={(e) => setAlis(e.target.value)} />
        </Alan>
        <Alan etiket="İade">
          <Girdi type="datetime-local" value={iade} onChange={(e) => setIade(e.target.value)} />
        </Alan>
        <Alan etiket="Kategori">
          <Secim value={kategoriId} onChange={(e) => setKategoriId(e.target.value)}>
            <KategoriSecenekleri kategoriler={kategoriler} />
          </Secim>
        </Alan>
        <div className="flex items-end">
          <Buton onClick={() => void sorgula()} disabled={islem.calisiyor} className="w-full">
            {islem.calisiyor ? "Sorgulanıyor…" : "Müsait araçları getir"}
          </Buton>
        </div>
      </div>
      <HataKutusu hata={islem.hata} />
      {islem.veri && (
        <p className="mb-2 text-xs text-slate-500">
          {islem.veri.length} araç bulundu. Dinamik çarpan = sezon × doluluk × (1 − erken rezervasyon indirimi), 0,50–3,00 aralığında.
        </p>
      )}
      <Tablo satirlar={islem.veri} bos="Sorgulamak için tarih seçip butona basın." />
      <SqlKutusu sonuc={islem.sonuc} />
    </Kart>
  );
}

function JsonSekmesi() {
  const [donanim, setDonanim] = useState("Premium");
  const [carplay, setCarplay] = useState("");
  const { sonuc, veri, hata, yukleniyor } = useVeri(`/api/araclar/json${sorguDizesi({ donanim, carplay })}`);

  return (
    <Kart
      baslik="filo.Arac.EkOzelliklerJson"
      aciklama="JSON sütununda donanım seviyesine göre arama. SQL Server 2025'te CREATE JSON INDEX, 2022'de JSON_VALUE üzerine kurulan hesaplanmış sütun indeksi (IX_Arac_DonanimSeviyesi) kullanılır."
    >
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Alan etiket="Donanım ($.donanim)">
          <Secim value={donanim} onChange={(e) => setDonanim(e.target.value)}>
            {["Standart", "Konfor", "Premium", "Lüks"].map((d) => (
              <option key={d}>{d}</option>
            ))}
          </Secim>
        </Alan>
        <Alan etiket="CarPlay ($.carplay)">
          <Secim value={carplay} onChange={(e) => setCarplay(e.target.value)}>
            <option value="">Fark etmez</option>
            <option value="true">Var</option>
            <option value="false">Yok</option>
          </Secim>
        </Alan>
      </div>
      <div className="mb-4">
        <BilgiKutusu>
          Sunumda SSMS'te aynı sorguyu <b>Include Actual Execution Plan</b> ile çalıştırırsanız tablo taraması yerine indeks
          üzerinde <b>Index Seek</b> görürsünüz.
        </BilgiKutusu>
      </div>
      <HataKutusu hata={hata} />
      <Yukleniyor aktif={yukleniyor} />
      <Tablo satirlar={veri} />
      <SqlKutusu sonuc={sonuc} />
    </Kart>
  );
}
