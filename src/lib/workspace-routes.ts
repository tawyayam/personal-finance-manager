export const appName = "إدارة المال الشخصي";

export const workspaceRoutes = {
  home: { href: "/", label: "الرئيسية" },
  transactions: { href: "/transactions", label: "المعاملات" },
  accounts: { href: "/accounts", label: "الحسابات" },
  more: { href: "/more", label: "المزيد" },
} as const;

export const moreSections = [
  { slug: "entrusted-money", label: "الأمانات" },
  { slug: "receivables", label: "مبالغ مستحقة لك" },
  { slug: "payables", label: "مبالغ عليك" },
  { slug: "budgets", label: "الميزانيات" },
  { slug: "savings", label: "الادخار والمخصصات" },
  { slug: "reports", label: "التقارير" },
  { slug: "categories", label: "التصنيفات" },
  { slug: "data", label: "البيانات" },
] as const;
