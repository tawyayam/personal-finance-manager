import type { Metadata } from "next";
import { signInWithGoogle } from "@/app/auth/actions";
import { getAuthConfig } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "تسجيل الدخول" };

const messages = {
  configuration: "تسجيل الدخول غير متاح حتى يكتمل إعداد التطبيق.",
  "sign-in": "تعذّر تسجيل الدخول باستخدام Google. حاول مرة أخرى.",
  profile: "تعذّر تجهيز مساحة العمل. حاول تسجيل الدخول مرة أخرى.",
  "sign-out": "تم تسجيل الخروج من هذا المتصفح، لكن تعذّر إنهاء الجلسة على الخادم.",
};

export default async function LoginPage({ searchParams }: PageProps<"/login">) {
  const { error } = await searchParams;
  const configured = getAuthConfig() !== null;
  const message = !configured
    ? messages.configuration
    : Object.entries(messages).find(([code]) => code === error)?.[1];

  return (
    <main className="grid min-h-svh place-items-center px-4 py-12">
      <section className="w-full max-w-sm rounded-lg border border-divider bg-surface p-6 shadow-panel sm:p-8">
        <h1 className="text-3xl font-semibold">تسجيل الدخول</h1>
        {message && <p className="mt-4 text-sm text-danger" role="status">{message}</p>}
        {configured && (
          <form action={signInWithGoogle} className="mt-6">
            <button
              type="submit"
              className="min-h-11 w-full cursor-pointer rounded-md bg-accent px-4 py-2 font-medium text-on-accent"
            >
              المتابعة باستخدام <bdi lang="en">Google</bdi>
            </button>
          </form>
        )}
      </section>
    </main>
  );
}
