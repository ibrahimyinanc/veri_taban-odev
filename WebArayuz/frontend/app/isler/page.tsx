"use client";

import { gonder, useIslem, useVeri, type Satir } from "@/lib/api";
import { BilgiKutusu, Buton, DurumRozeti, HataKutusu, Kart, SayfaBasligi, SqlKutusu, Tablo } from "@/components/ui";

type Joblar = { joblar: Satir[]; agentDurumu: string | null };

export default function IslerSayfasi() {
  const joblar = useVeri<Joblar>("/api/joblar");
  const gecmis = useVeri("/api/joblar/yedek-gecmisi");
  const islem = useIslem<unknown>();

  const yenile = () => {
    void joblar.yenile();
    void gecmis.yenile();
  };

  const jobBaslat = (jobAdi: string) =>
    void islem.calistir(() => gonder<unknown>("/api/joblar/baslat", { jobAdi })).then(() => setTimeout(yenile, 4000));

  const yedekAl = (tur: string) => void islem.calistir(() => gonder<unknown>("/api/joblar/yedek", { tur })).then(yenile);

  const arsivle = () => void islem.calistir(() => gonder<unknown>("/api/joblar/arsivle")).then(yenile);

  const agent = joblar.veri?.agentDurumu ?? null;
  const agentCalisiyor = agent === "Running";

  return (
    <>
      <SayfaBasligi
        baslik="SQL Server Agent Job'ları"
        aciklama="Yedekleme (WITH COMPRESSION, CHECKSUM ve RESTORE VERIFYONLY) ile süresi dolan rezervasyonların arşivlenmesi (idempotent, parçalar halinde) zamanlanmış job'lardır. Agent kapalıysa prosedürler buradan doğrudan çalıştırılabilir."
        nesneler={["msdb.dbo.sp_start_job", "denetim.usp_VeritabaniYedekle", "denetim.usp_SuresiDolanRezervasyonlariArsivle", "denetim.YedekLog"]}
      />

      <Kart
        baslik="Job listesi"
        sag={
          <div className="flex items-center gap-2 text-xs text-slate-600">
            SQL Server Agent: <DurumRozeti durum={agentCalisiyor ? "Başarılı" : "Başarısız"} />
            <span>{agent ?? "?"}</span>
            <Buton tur="ikincil" onClick={yenile}>
              Yenile
            </Buton>
          </div>
        }
      >
        {!agentCalisiyor && agent && (
          <div className="mb-3">
            <BilgiKutusu tur="uyari">
              Agent servisi çalışmıyor; zamanlanmış job'lar tetiklenmez. SSMS Object Explorer'da SQL Server Agent → Start ile
              başlatabilir ya da aşağıdaki doğrudan çalıştırma butonlarını kullanabilirsiniz.
            </BilgiKutusu>
          </div>
        )}
        <HataKutusu hata={joblar.hata} />
        <Tablo
          satirlar={joblar.veri?.joblar}
          sutunlar={["JobAdi", "Aktif", "Zamanlama", "SonCalisma", "SonDurum", "SonrakiCalisma"]}
          bos="Job bulunamadı. 03 numaralı script çalıştırıldı mı?"
          satirSonu={(s) => (
            <Buton tur="ikincil" onClick={() => jobBaslat(String(s.JobAdi))} disabled={islem.calisiyor || !agentCalisiyor}>
              Başlat
            </Buton>
          )}
        />
        <SqlKutusu sonuc={joblar.sonuc} />
      </Kart>

      <Kart
        className="mt-6"
        baslik="Doğrudan çalıştır"
        aciklama="Job'ların çağırdığı prosedürleri beklemeden çalıştırır."
        sag={
          <div className="flex flex-wrap gap-2">
            <Buton onClick={() => yedekAl("FULL")} disabled={islem.calisiyor}>
              Tam yedek al
            </Buton>
            <Buton tur="ikincil" onClick={() => yedekAl("LOG")} disabled={islem.calisiyor}>
              Log yedeği al
            </Buton>
            <Buton tur="ikincil" onClick={arsivle} disabled={islem.calisiyor}>
              Arşivlemeyi çalıştır
            </Buton>
          </div>
        }
      >
        {islem.calisiyor && <p className="text-sm text-slate-500">Çalışıyor…</p>}
        <HataKutusu hata={islem.hata} />
        {islem.sonuc && (
          <>
            <Tablo
              satirlar={
                Array.isArray(islem.sonuc.veri)
                  ? (islem.sonuc.veri as Satir[])
                  : islem.sonuc.veri
                    ? [islem.sonuc.veri as Satir]
                    : []
              }
            />
            <SqlKutusu sonuc={islem.sonuc} acik />
          </>
        )}
      </Kart>

      <Kart className="mt-6" baslik="Yedek geçmişi" aciklama="denetim.YedekLog">
        <HataKutusu hata={gecmis.hata} />
        <Tablo satirlar={gecmis.veri} />
      </Kart>
    </>
  );
}
