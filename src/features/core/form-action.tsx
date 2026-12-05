import { redirect } from "next/navigation";
import { saveCore } from "./actions";
import { CoreFormClient, type Confirmation, type FormConfig } from "./form";

export function CoreForm({ config, subject, confirmation, submit }: {
  config: FormConfig; subject: string; confirmation?: Confirmation; submit?: string;
}) {
  const { entity, id, version, operation } = config;

  async function save(values: Record<string, string>) {
    "use server";
    const result = await saveCore(entity, subject, { ...values, id, version, operation });
    if (entity === "transaction" && operation === "create" && "id" in result) {
      redirect("/transactions/" + result.id + "?saved=1");
    }
    return result;
  }

  return <CoreFormClient config={config} save={save} confirmation={confirmation} submit={submit} />;
}
