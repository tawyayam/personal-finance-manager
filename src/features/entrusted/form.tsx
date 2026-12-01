import { saveEntrusted, type EntrustedOperation } from "./actions";
import { EntrustedFormClient, type EntrustedFormContext } from "./form-client";

export function EntrustedForm({ subject, command, context }: {
  subject: string; command: EntrustedOperation; context?: EntrustedFormContext;
}) {
  async function save(values: Record<string, string>) {
    "use server";
    return saveEntrusted(subject, command, values);
  }

  return <EntrustedFormClient command={command} context={context} save={save} />;
}
