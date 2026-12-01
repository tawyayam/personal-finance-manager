-- The account provider describes how the user registered. AMR describes this session.
alter policy profiles_select_own
  on finance_private.profiles
  using (
    user_id = (select auth.uid())
    and (select auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and (select auth.jwt() ->> 'is_anonymous') = 'false'
    and (select auth.jwt() -> 'amr') @> '[{"method":"oauth"}]'::jsonb
  );

alter policy profiles_insert_own
  on finance_private.profiles
  with check (
    user_id = (select auth.uid())
    and (select auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and (select auth.jwt() ->> 'is_anonymous') = 'false'
    and (select auth.jwt() -> 'amr') @> '[{"method":"oauth"}]'::jsonb
    and opening_date is null
    and data_version = 0
  );
