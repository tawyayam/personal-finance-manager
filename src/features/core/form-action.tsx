import { saveCore } from "./actions";
import { CoreFormClient, type Confirmation, type FormConfig } from "./form";

export function CoreForm({ config, subject, confirmation, submit }: {
  config: FormConfig; subject: string; confirmation?: Confirmation; submit?: string;
}) {
  const { entity, id, version, operation } = config;

  async function save(values: Record<string, string>) {
    "use server";
    return saveCore(entity, subject, { ...values, id, version, operation });
  }

  return <CoreFormClient config={config} save={save} confirmation={confirmation} submit={submit} />;
}
