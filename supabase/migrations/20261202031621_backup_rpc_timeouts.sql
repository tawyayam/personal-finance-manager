-- Supabase's authenticated role defaults to eight seconds. Keep the longer
-- budget local to backup RPCs for revision-heavy imports and rollback checks.
alter function public.preview_workspace_backup(jsonb) set statement_timeout = '45s';
alter function public.restore_workspace_backup(jsonb, text, text, boolean) set statement_timeout = '45s';
alter function public.restore_workspace_backup(jsonb, text, text, boolean) set lock_timeout = '35s';
notify pgrst, 'reload schema';
