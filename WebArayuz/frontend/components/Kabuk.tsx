"use client";

import { useEffect, useState, type ReactNode } from "react";
import { usePathname } from "next/navigation";
import { Menu, Moon, Sun, X } from "lucide-react";
import Kenar, { MENU } from "@/components/Kenar";
import { API_ADRESI } from "@/lib/api";
import { useTema } from "@/lib/tema";

type Saglik = "kontrol" | "bagli" | "yok";

function useSaglik() {
  const [durum, setDurum] = useState<Saglik>("kontrol");
  const [mesaj, setMesaj] = useState("");
  useEffect(() => {
    let iptal = false;
    const kontrol = async () => {
      try {
        const y = await fetch(`${API_ADRESI}/api/saglik`, { cache: "no-store" });
        const g = await y.json().catch(() => null);
        if (iptal) return;
        if (y.ok) {
          setDurum("bagli");
          setMesaj(`Bağlı · ${g?.veritabani ?? ""}`);
        } else {
          setDurum("yok");
          setMesaj(g?.hata ? `Veritabanı hatası: ${g.hata}` : `API hatası (HTTP ${y.status})`);
        }
      } catch {
        if (!iptal) {
          setDurum("yok");
          setMesaj(`API'ye ulaşılamıyor (${API_ADRESI})`);
        }
      }
    };
    void kontrol();
    const t = window.setInterval(kontrol, 30000);
    return () => {
      iptal = true;
      window.clearInterval(t);
    };
  }, []);
  return { durum, mesaj };
}

export default function Kabuk({ children }: { children: ReactNode }) {
  const [menuAcik, setMenuAcik] = useState(false);
  const { tema, degistir } = useTema();
  const saglik = useSaglik();
  const yol = usePathname();
  const baslik =
    MENU.flatMap((g) => g.ogeler).find((m) => (m.yol === "/" ? yol === "/" : yol.startsWith(m.yol)))?.ad ?? "";

  const nokta = saglik.durum === "bagli" ? "bg-emerald-500" : saglik.durum === "yok" ? "bg-rose-500" : "bg-amber-400";

  return (
    <div className="flex min-h-screen">
      {/* Masaüstü kenar çubuğu */}
      <aside className="sticky top-0 hidden h-screen w-64 shrink-0 border-r border-slate-200 bg-white md:block">
        <Kenar />
      </aside>

      {/* Mobil çekmece */}
      {menuAcik && (
        <div className="fixed inset-0 z-40 md:hidden">
          <div className="absolute inset-0 bg-slate-950/40" onClick={() => setMenuAcik(false)} />
          <aside className="absolute inset-y-0 left-0 w-72 border-r border-slate-200 bg-white shadow-xl">
            <button
              className="absolute right-3 top-5 rounded-md p-1.5 text-slate-500 hover:bg-slate-100"
              onClick={() => setMenuAcik(false)}
              aria-label="Menüyü kapat"
            >
              <X className="h-5 w-5" />
            </button>
            <Kenar kapat={() => setMenuAcik(false)} />
          </aside>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-30 flex h-14 items-center gap-3 border-b border-slate-200 bg-white/80 px-4 backdrop-blur lg:px-8">
          <button
            className="rounded-md p-1.5 text-slate-600 hover:bg-slate-100 md:hidden"
            onClick={() => setMenuAcik(true)}
            aria-label="Menüyü aç"
          >
            <Menu className="h-5 w-5" />
          </button>
          <div className="text-sm font-medium text-slate-900">{baslik}</div>

          <div className="ml-auto flex items-center gap-2">
            <div
              className="hidden items-center gap-2 rounded-full border border-slate-200 px-3 py-1 text-xs text-slate-600 sm:flex"
              title={saglik.mesaj}
            >
              <span className={`h-2 w-2 rounded-full ${nokta}`} />
              <span className="max-w-[16rem] truncate">
                {saglik.durum === "kontrol" ? "Bağlantı kontrol ediliyor…" : saglik.mesaj}
              </span>
            </div>
            <button
              onClick={degistir}
              className="rounded-lg border border-slate-200 p-2 text-slate-600 hover:bg-slate-100 hover:text-slate-900"
              aria-label={tema === "koyu" ? "Açık temaya geç" : "Koyu temaya geç"}
              title={tema === "koyu" ? "Açık tema" : "Koyu tema"}
            >
              {tema === "koyu" ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
            </button>
          </div>
        </header>

        <main className="mx-auto w-full max-w-[1600px] flex-1 px-4 py-6 lg:px-8">{children}</main>
      </div>
    </div>
  );
}
