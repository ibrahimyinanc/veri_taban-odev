"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  Activity,
  BarChart3,
  CalendarClock,
  Car,
  ClipboardCheck,
  FileText,
  Gauge,
  KeyRound,
  LayoutDashboard,
  ShieldAlert,
  ScrollText,
  Undo2,
  Users,
  type LucideIcon,
} from "lucide-react";

type Oge = { yol: string; ad: string; nesne: string; ikon: LucideIcon };

export const MENU: { grup: string; ogeler: Oge[] }[] = [
  {
    grup: "Genel",
    ogeler: [
      { yol: "/", ad: "Panel", nesne: "Indexed View · Özet", ikon: LayoutDashboard },
      { yol: "/raporlar", ad: "Raporlar", nesne: "DATE_BUCKET · DATETRUNC", ikon: BarChart3 },
    ],
  },
  {
    grup: "Operasyon",
    ogeler: [
      { yol: "/araclar", ad: "Araçlar", nesne: "View · iTVF · JSON", ikon: Car },
      { yol: "/fiyat", ad: "Dinamik Fiyat", nesne: "SP OUTPUT · Scalar UDF", ikon: Gauge },
      { yol: "/kiralama", ad: "Kiralama", nesne: "Transaction · RCSI", ikon: KeyRound },
      { yol: "/iade", ad: "Araç İade", nesne: "Transaction · Depozito", ikon: Undo2 },
      { yol: "/sozlesmeler", ad: "Aktif Sözleşmeler", nesne: "WITH CHECK OPTION", ikon: FileText },
      { yol: "/musteriler", ad: "Müşteriler", nesne: "OFFSET/FETCH · Çoklu sonuç", ikon: Users },
      { yol: "/hasar", ad: "Hasar Kaydı", nesne: "AFTER INSERT Trigger", ikon: ShieldAlert },
    ],
  },
  {
    grup: "Yönetim",
    ogeler: [
      { yol: "/bakim", ad: "Ay Sonu Kontrolü", nesne: "Cursor vs Set-based", ikon: ClipboardCheck },
      { yol: "/isler", ad: "Agent Job'ları", nesne: "Yedek · Arşiv", ikon: CalendarClock },
      { yol: "/denetim", ad: "Denetim", nesne: "IslemLog · HataLog", ikon: ScrollText },
    ],
  },
];

export default function Kenar({ kapat }: { kapat?: () => void }) {
  const yol = usePathname();
  return (
    <div className="flex h-full flex-col">
      <div className="flex items-center gap-3 px-5 py-5">
        <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-teal-600 text-white">
          <Car className="h-5 w-5" strokeWidth={2.2} />
        </div>
        <div className="leading-tight">
          <div className="text-sm font-semibold text-slate-900">Araç Kiralama</div>
          <div className="text-[11px] text-slate-500">Filo · Hasar · Dinamik Fiyat</div>
        </div>
      </div>

      <nav className="flex-1 overflow-y-auto px-3 pb-4">
        {MENU.map((g) => (
          <div key={g.grup} className="mt-3 first:mt-0">
            <div className="px-3 pb-1.5 text-[10px] font-semibold uppercase tracking-wider text-slate-400">{g.grup}</div>
            {g.ogeler.map((m) => {
              const aktif = m.yol === "/" ? yol === "/" : yol.startsWith(m.yol);
              const Ikon = m.ikon;
              return (
                <Link
                  key={m.yol}
                  href={m.yol}
                  onClick={kapat}
                  className={`group mb-0.5 flex items-center gap-3 rounded-lg px-3 py-2 transition-colors ${
                    aktif ? "bg-teal-50 text-teal-800" : "text-slate-600 hover:bg-slate-100 hover:text-slate-900"
                  }`}
                >
                  <Ikon className={`h-4 w-4 shrink-0 ${aktif ? "text-teal-700" : "text-slate-400 group-hover:text-slate-600"}`} />
                  <div className="min-w-0">
                    <div className={`text-sm ${aktif ? "font-medium" : ""}`}>{m.ad}</div>
                    <div className={`truncate text-[11px] ${aktif ? "text-teal-700/80" : "text-slate-400"}`}>{m.nesne}</div>
                  </div>
                </Link>
              );
            })}
          </div>
        ))}
      </nav>

      <div className="border-t border-slate-200 px-5 py-3 text-[11px] leading-relaxed text-slate-400">
        <div className="flex items-center gap-1.5">
          <Activity className="h-3 w-3" /> SQL Server 2022 · AracKiralamaDB
        </div>
        .NET 8 Web API · Next.js
      </div>
    </div>
  );
}
