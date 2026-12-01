import { saveSavings, type SavingsOperation } from "./data";
import { SavingsFormClient, type SavingsFormContext } from "./form-client";

export function SavingsForm({ subject, command, context }: {
  subject: string; command: SavingsOperation; context?: SavingsFormContext;
}) {
  async function save(values: Record<string, string>) {
    "use server";
    return saveSavings(subject, command, values);
  }

  return <SavingsFormClient command={command} context={context} save={save} />;
}
