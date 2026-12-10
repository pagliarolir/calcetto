\set ON_ERROR_STOP 1
\pset footer off
-- Conti azzerati (migrazione 75): spese e pagamenti di prima del taglio non contano più (spese nel cestino, pagamenti
-- 'archived'), fuori dallo storico; i cartellini di chi non deve più niente del campo tolti con la punizione; registro in pay_resets.
insert into auth.users (email, raw_user_meta_data)
select lower(n) || '@x.it', jsonb_build_object('first_name', n) from unnest(array['Leader', 'Bobbo', 'Riccardo', 'Marco', 'Luca', 'Toni']) n;
update profiles set nickname = 'Bobbo' where first_name = 'Bobbo';
create temp table ids as select first_name n, id from profiles; grant select on ids to authenticated, anon;
create function as_user(p text) returns void language sql as $$ select set_config('request.jwt.claim.sub', (select id::text from ids where n = p), false) $$;
create function pid(p text) returns uuid language sql as $$ select id from ids where n = p $$;
grant execute on function as_user(text), pid(text) to authenticated, anon;
select as_user('Leader'), pay_set_visibility(true, '{}');
\ir pay_plan_check.sql
create function spesa(p_payer text, p_each int, p_who text[], p_title text, p_at timestamptz, p_match uuid default null) returns bigint language plpgsql as $$
declare e bigint;
begin
  insert into pay_expenses (title, amount_cents, payer_id, match_id, created_at) values (p_title, p_each * cardinality(p_who), pid(p_payer), p_match, p_at) returning id into e;
  insert into pay_shares (expense_id, user_id, amount_cents) select e, pid(u), p_each from unnest(p_who) u;
  return e;
end $$;
create function pagato(p_from text, p_to text, p_cents int, p_status text, p_at timestamptz) returns void language sql as $$
  insert into pay_settlements (from_id, to_id, amount_cents, method, status, created_at, decided_at)
  values (pid(p_from), pid(p_to), p_cents, 'cash', p_status, p_at, case when p_status <> 'pending' then p_at end) $$;

\echo '--- 1) la migrazione ha registrato il suo azzeramento: taglio al 26 novembre 2026 alle 00:00 (fino al 25 incluso), ora di Roma'
select count(*) as azzeramenti, bool_and(cut_at = timestamp '2026-11-26 00:00' at time zone 'Europe/Rome') as taglio_25_novembre from pay_resets;

\echo '--- 2) prima del taglio (5 giorni fa): campo di Riccardo, birre di Bobbo, Riccardo salda Bobbo, Marco segna in attesa;'
\echo '       partita di 6 giorni fa con la spesa inserita ieri (conta la data della partita); dopo: campo di ieri e Marco dà 5 €'
insert into matches (starts_at, nominal_date) values
  (now() - interval '10 days', (now() - interval '10 days')::date),
  (now() - interval '6 days', (now() - interval '6 days')::date),
  (now() - interval '1 day', (now() - interval '1 day')::date);
create temp table mm as select row_number() over (order by starts_at) k, id from matches;
select spesa('Riccardo', 750, array['Riccardo', 'Bobbo', 'Marco', 'Toni'], 'Campo vecchio', now() - interval '10 days', (select id from mm where k = 1)) is not null as vecchio_campo,
       spesa('Bobbo', 300, array['Bobbo', 'Riccardo'], 'Birre', now() - interval '8 days') is not null as birre,
       spesa('Luca', 1000, array['Luca', 'Marco'], 'Campo inserito tardi', now() - interval '1 day', (select id from mm where k = 2)) is not null as campo_tardi,
       spesa('Riccardo', 1000, array['Riccardo', 'Bobbo', 'Marco'], 'Campo nuovo', now() - interval '20 hours', (select id from mm where k = 3)) is not null as campo_nuovo;
select pagato('Riccardo', 'Bobbo', 300, 'confirmed', now() - interval '7 days'), pagato('Marco', 'Riccardo', 750, 'pending', now() - interval '6 days'),
       pagato('Marco', 'Riccardo', 500, 'confirmed', now() - interval '1 hour');
-- cartellini del campo vecchio: Toni rosso (in punizione), Bobbo e Marco gialli
insert into punishments (user_id, ends_at, reason) values (pid('Toni'), null, 'Quota del campo non pagata');
insert into pay_cards (user_id, color, match_id, punishment_id) values
  (pid('Toni'), 'yellow', (select id from mm where k = 1), null),
  (pid('Toni'), 'red', (select id from mm where k = 1), (select max(id) from punishments)),
  (pid('Bobbo'), 'yellow', (select id from mm where k = 1), null),
  (pid('Marco'), 'yellow', (select id from mm where k = 1), null);
insert into pay_card_checks (match_id, waiting) values ((select id from mm where k = 2), array[pid('Marco')]);

\echo '--- 3) azzeramento a 5 giorni fa: 3 spese, 2 pagamenti (anche quello in attesa), 2 cartellini di Toni'
select pay_reset_before(now() - interval '5 days') as fatto;

\echo '--- 4) conta solo il dopo: Bobbo dà 10 € a Riccardo, Marco 5 €; nessuno in attesa'
select (select n from ids where id = user_id) chi, net_cents from pay_balances() order by 1;
select (select n from ids where id = from_id) da, (select n from ids where id = to_id) a, amount_cents from pay_plan() order by 1;
select plan_check();
select count(*) as in_attesa from pay_settlements where status = 'pending';
select (select array_agg(title order by title) from pay_expenses where deleted_at is null) as spese_rimaste;

\echo '--- 5) Toni libero (cartellini tolti, punizione finita, avviso); Bobbo e Marco gialli: devono ancora il campo nuovo'
select (select n from ids where id = user_id) chi, color, cleared_at is not null as tolto from pay_cards order by 1, 2;
select revoked_at is not null as punizione_finita from punishments where user_id = pid('Toni');
select title, body from notifications where user_id = pid('Toni') and kind = 'pay_card_cleared';
select cardinality(waiting) as in_attesa_partita_vecchia from pay_card_checks where match_id = (select id from mm where k = 2);

\echo '--- 6) Riccardo: nello storico solo il pagamento nuovo, niente archiviati; tra le spese solo il campo nuovo'
select as_user('Riccardo');
select jsonb_array_length(o->'history') as storico, o->'history'->0->>'amount_cents' as importo, o->'history'->0->>'status' as stato,
       jsonb_array_length(o->'expenses') as spese, jsonb_array_length(o->'pending') as in_attesa
from pay_overview() o;
reset role;

\echo '--- 7) registro: righe toccate con lo stato di prima; un secondo azzeramento non trova più niente'
select cardinality(expenses) as spese, (select array_agg(s->>'status' order by s->>'status') from jsonb_array_elements(settlements) s) as stati_prima,
       cardinality(cards) as cartellini from pay_resets order by id desc limit 1;
select pay_reset_before(now() - interval '5 days') as di_nuovo;

\echo '--- 8) la funzione è interna: nessuno la chiama dall''app'
select has_function_privilege('authenticated', 'public.pay_reset_before(timestamptz)', 'execute') as authenticated,
       has_function_privilege('anon', 'public.pay_reset_before(timestamptz)', 'execute') as anon;
