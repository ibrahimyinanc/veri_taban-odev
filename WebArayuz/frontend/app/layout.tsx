import type { Metadata } from "next";
import type { ReactNode } from "react";
import Kabuk from "@/components/Kabuk";
import { TEMA_BETIGI, TemaSaglayici } from "@/lib/tema";
import "./globals.css";

export const metadata: Metadata = {
  title: "Araç Kiralama — Veritabanı Programlama",
  description: "Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi",
};

export default function KokDuzen({ children }: { children: ReactNode }) {
  return (
    <html lang="tr" suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: TEMA_BETIGI }} />
      </head>
      <body>
        <TemaSaglayici>
          <Kabuk>{children}</Kabuk>
        </TemaSaglayici>
      </body>
    </html>
  );
}
