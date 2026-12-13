import type { Metadata } from "next";
import type { ReactNode } from "react";
import Kenar from "@/components/Kenar";
import "./globals.css";

export const metadata: Metadata = {
  title: "Araç Kiralama — Veritabanı Programlama",
  description: "Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi",
};

export default function KokDuzen({ children }: { children: ReactNode }) {
  return (
    <html lang="tr">
      <body>
        <div className="flex min-h-screen">
          <Kenar />
          <main className="min-w-0 flex-1 px-6 py-6 lg:px-10">{children}</main>
        </div>
      </body>
    </html>
  );
}
