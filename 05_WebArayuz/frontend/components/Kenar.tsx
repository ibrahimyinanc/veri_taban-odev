"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

const MENU: { yol: string; ad: string; nesne: string }[] = [
  { yol: "/", ad: "Panel", nesne: "Indexed View · Özet" },
  { yol: "/araclar", ad: "Araçlar", nesne: "View · iTVF · JSON" },
  { yol: "/fiyat", ad: "Dinamik Fiyat", nesne: "SP OUTPUT · Scalar UDF" },
  { yol: "/kiralama", ad: "Kiralama", nesne: "Transaction · RCSI" },
  { yol: "/sozlesmeler", ad: "Aktif Sözleşmeler", nesne: "WITH CHECK OPTION" },
  { yol: "/hasar", ad: "Hasar Kaydı", nesne: "AFTER INSERT Trigger" },
  { yol: "/raporlar", ad: "Raporlar", nesne: "Indexed View · DATE_BUCKET" },
  { yol: "/bakim", ad: "Ay Sonu Kontrolü", nesne: "Cursor vs Set-based" },
  { yol: "/isler", ad: "Agent Job'ları", nesne: "Yedek · Arşiv" },
  { yol: "/denetim", ad: "Denetim", nesne: "IslemLog · HataLog" },
];

export default function Kenar() {
  const yol = usePathname();
  return (
    <aside className="sticky top-0 hidden h-screen w-64 shrink-0 flex-col bg-slate-900 text-slate-300 md:flex">
      <div className="border-b border-slate-800 px-5 py-4">
        <div className="text-sm font-semibold text-white">Araç Kiralama</div>
        <div className="text-[11px] text-slate-400">Filo · Hasar · Dinamik Fiyat</div>
      </div>
      <nav className="flex-1 overflow-y-auto px-2 py-3">
        {MENU.map((m) => {
          const aktif = m.yol === "/" ? yol === "/" : yol.startsWith(m.yol);
          return (
            <Link
              key={m.yol}
              href={m.yol}
              className={`mb-0.5 block rounded-md px-3 py-2 ${aktif ? "bg-slate-800 text-white" : "hover:bg-slate-800/60 hover:text-white"}`}
            >
              <div className="text-sm">{m.ad}</div>
              <div className={`text-[11px] ${aktif ? "text-teal-300" : "text-slate-500"}`}>{m.nesne}</div>
            </Link>
          );
        })}
      </nav>
      <div className="border-t border-slate-800 px-5 py-3 text-[11px] text-slate-500">
        SQL Server · AracKiralamaDB
        <br />
        .NET 8 Web API · Next.js
      </div>
    </aside>
  );
}
