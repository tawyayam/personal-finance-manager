# Personal Finance Manager

An Arabic-first, right-to-left Next.js application for personal finances. Milestone 1 provides the application shell and the route placeholders for the workspace.

## Local development

Use Node.js 22.13 or newer and the pnpm version pinned in [package.json](package.json).

```sh
pnpm install --frozen-lockfile
pnpm dev
```

Open [http://localhost:3000](http://localhost:3000).

## Checks

```sh
pnpm lint
pnpm build
pnpm start
```

The build checks TypeScript. `pnpm start` serves the production build. For a UI smoke check, open the four primary destinations and a section under **المزيد**. Check the bottom navigation at 360 and 412 CSS px, the right sidebar on desktop, keyboard focus, and the light appearance with either system color preference.

## Environment variables

The shell runs without environment variables. [.env.example](.env.example) lists the [Supabase project URL and publishable key](https://supabase.com/docs/guides/getting-started/quickstarts/nextjs) for the later integration.

| Environment | Configuration once Supabase is integrated |
| --- | --- |
| Local | Copy `.env.example` to `.env.local` and set the development project's values. |
| Vercel Preview | Set the variables in the Preview environment using the development or preview project's values. |
| Vercel Production | Set the variables in the Production environment using the production project's values. |

Next.js exposes variables prefixed with `NEXT_PUBLIC_` to the browser. Keep secret and service-role keys server-side, and keep local credentials out of version control.
