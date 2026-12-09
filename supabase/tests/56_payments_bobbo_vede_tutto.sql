\set ON_ERROR_STOP 1
\pset footer off
-- Pagamenti (migrazione 74): Bobbo vede tutti i conti come il Leader (debiti, spese, pagamenti),
-- ma solo in lettura: non ha i poteri del Leader. Un giocatore semplice vede solo i propri.
insert into auth.users (email, raw_user_meta_data)
select 'u'||g||'@x.it', jsonb_build_object('first_name', 'P'||g) from generate_series(1,5) g;
create temp table ids as select first_name n, id from profiles; grant select on ids to authenticated, anon;
create function as_user(p text) returns void language sql as $$ select set_config('request.jwt.claim.sub', (select id::text from ids where n = p), false) $$;
create function pid(p text) returns uuid language sql as $$ select id from ids where n = p $$;
grant execute on function as_user(text), pid(text) to authenticated, anon;
update profiles set nickname = 'Bobbo' where id = pid('P5');

set role authenticated;
-- P2 paga un campo diviso tra P2, P3, P4 (Bobbo non c'entra)
select as_user('P2'), pay_add_expense('Campo', 3000, pid('P2'), array[pid('P2'), pid('P3'), pid('P4')]) is not null as spesa;
-- P3 segna di aver pagato P2: resta in attesa
select as_user('P3'), pay_mark_paid(pid('P2'), 1000, 'cash') is not null as segnato;

\echo '--- Bobbo vede debiti, spese e pagamenti in attesa degli altri; non è «boss» e non ha le impostazioni'
select as_user('P5'),
       (pay_overview() ->> 'see_all')::boolean as vede_tutto,
       (pay_overview() ->> 'boss')::boolean as boss,
       jsonb_array_length(pay_overview() -> 'transfers') as debiti,
       jsonb_array_length(pay_overview() -> 'expenses') as spese,
       jsonb_array_length(pay_overview() -> 'pending') as in_attesa,
       pay_overview() -> 'settings' is null or pay_overview() -> 'settings' = 'null'::jsonb as niente_impostazioni;
\echo '--- P4 (giocatore semplice) vede solo il proprio debito'
select as_user('P4'),
       (pay_overview() ->> 'see_all')::boolean as vede_tutto,
       jsonb_array_length(pay_overview() -> 'transfers') as debiti,
       jsonb_array_length(pay_overview() -> 'pending') as in_attesa;
\echo '--- Bobbo non può confermare al posto di chi riceve né segnare pagamenti per altri'
select as_user('P5');
do $$ begin
  begin
    perform pay_decide((select id from pay_settlements where status = 'pending' limit 1), true);
    raise exception 'Bobbo non deve poter confermare';
  exception when others then
    if sqlerrm = 'Bobbo non deve poter confermare' then raise; end if;
  end;
  begin
    perform pay_mark_paid(pid('P2'), 1000, 'cash', pid('P4'));
    raise exception 'Bobbo non deve poter segnare per altri';
  exception when others then
    if sqlerrm = 'Bobbo non deve poter segnare per altri' then raise; end if;
  end;
end $$;
do $$ begin
  perform as_user('P5');
  if not (pay_overview() ->> 'see_all')::boolean then raise exception 'Bobbo deve vedere tutto'; end if;
  if (pay_overview() ->> 'boss')::boolean then raise exception 'Bobbo non è il Leader'; end if;
  if jsonb_array_length(pay_overview() -> 'transfers') < 2 then raise exception 'Bobbo deve vedere i debiti degli altri'; end if;
  if jsonb_array_length(pay_overview() -> 'expenses') <> 1 then raise exception 'Bobbo deve vedere la spesa degli altri'; end if;
  perform as_user('P4');
  if (pay_overview() ->> 'see_all')::boolean then raise exception 'P4 non deve vedere tutto'; end if;
  if jsonb_array_length(pay_overview() -> 'transfers') <> 1 then raise exception 'P4 vede solo il suo debito'; end if;
  if jsonb_array_length(pay_overview() -> 'pending') <> 0 then raise exception 'P4 non vede i pagamenti degli altri'; end if;
end $$;
reset role;
\echo '    ok'
