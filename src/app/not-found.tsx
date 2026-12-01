import Link from "next/link";
import { workspaceRoutes } from "@/lib/workspace-routes";

export default function NotFound() {
  return (
    <main className="mx-auto max-w-5xl px-4 py-12 sm:px-6 lg:px-8">
      <h1 className="text-3xl font-semibold">الصفحة غير موجودة</h1>
      <Link
        href={workspaceRoutes.home.href}
        className="mt-4 inline-flex min-h-11 items-center rounded-md font-medium text-accent underline underline-offset-4"
      >
        العودة إلى الرئيسية
      </Link>
    </main>
  );
}
