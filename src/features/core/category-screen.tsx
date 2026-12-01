import { CoreForm } from "./form-action";
import { loadCoreWorkspace } from "./queries";
import { categoryKindSchema } from "./model";
import { Heading, LoadError, panel, Status } from "./presentation";

export async function CategoryScreen({ saved }: { saved: boolean }) {
  const data = await loadCoreWorkspace("categories");
  const labels = { income: "تصنيفات الدخل", expense: "تصنيفات المصروفات" };

  return (
    <>
      <Heading title="التصنيفات" back={{ title: "المزيد", href: "/more" }} />
      {!data ? <LoadError href="/more/categories" /> : (
        <>
          {saved && <p role="status" className="mb-4 text-sm text-success">أُضيف التصنيف.</p>}
          <section className={panel + " mb-5 space-y-3 p-4 sm:p-5"} aria-labelledby="category-add">
            <h2 id="category-add" className="font-semibold">إضافة تصنيف</h2>
            <CoreForm
              key={data.workspace.data_version}
              subject={data.subject}
              config={{ entity: "category", operation: "create", id: crypto.randomUUID(), version: data.workspace.data_version }}
              submit="إضافة التصنيف"
            />
          </section>
          <div className="grid items-start gap-4 lg:grid-cols-2">
            {categoryKindSchema.options.map((kind) => {
              const entries = data.workspace.categories.filter((category) => category.kind === kind);
              return (
                <section key={kind} className={panel} aria-labelledby={kind + "-categories"}>
                  <h2 id={kind + "-categories"} className="border-b border-divider px-4 py-3 font-semibold">{labels[kind]}</h2>
                  {entries.length === 0 ? <p className="p-4 text-sm text-muted">لا توجد تصنيفات.</p> : (
                    <ul className="divide-y divide-divider">
                      {entries.map((category) => {
                        const form = { entity: "category", id: category.id, version: data.workspace.data_version, category } as const;
                        return (
                          <li key={category.id} className="p-4">
                            <details>
                              <summary className="cursor-pointer font-medium">
                                <bdi className="wrap-anywhere">{category.name}</bdi>
                                {category.is_archived && <span className="ms-2 text-sm"><Status>مؤرشف</Status></span>}
                              </summary>
                              <div className="mt-3 space-y-3">
                                <CoreForm config={{ ...form, operation: "rename" }} subject={data.subject} submit="حفظ الاسم" />
                                {!category.is_archived && <CoreForm config={{ ...form, operation: "archive" }} subject={data.subject} confirmation={{
                                  label: "أرشفة التصنيف", title: "أرشفة التصنيف", submit: "أرشفة التصنيف",
                                  description: 'يبقى تصنيف «' + category.name + '» في المعاملات السابقة ويختفي من خيارات المعاملات الجديدة.',
                                }} />}
                              </div>
                            </details>
                          </li>
                        );
                      })}
                    </ul>
                  )}
                </section>
              );
            })}
          </div>
        </>
      )}
    </>
  );
}
