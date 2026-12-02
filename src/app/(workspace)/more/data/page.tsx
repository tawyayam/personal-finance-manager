import type { Metadata } from "next";
import { BackupScreen } from "@/features/backup/screen";

export const metadata: Metadata = { title: "البيانات" };

export default function DataPage() {
  return <BackupScreen canExport />;
}
