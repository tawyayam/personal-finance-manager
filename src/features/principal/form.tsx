import { savePrincipal, type PrincipalOperation } from "./actions";
import { PrincipalFormClient, type PrincipalFormContext } from "./form-client";

export function PrincipalForm({ subject, command, context }: {
  subject: string; command: PrincipalOperation; context?: PrincipalFormContext;
}) {
  async function save(values: Record<string, string>) {
    "use server";
    return savePrincipal(subject, command, values);
  }

  return <PrincipalFormClient command={command} context={context} save={save} />;
}
