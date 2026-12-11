\set ON_ERROR_STOP 1
\pset footer off
-- Conti senza pagamenti doppi (migrazione 76): chi riceve che segna «Ricevuti» mentre c'è un «Ho pagato» in attesa
-- conferma quello; il secondo tocco su «Ricevuto» non dà errore.
insert into auth.users (email, raw_user_meta_data)
select lower(n) || '@x.it', jsonb_build_object('first_name', n) from unnest(array['Leader', 'Bobbo', 'Riccardo', 'Maurizio']) n;
update profiles set nickname = 'Bobbo' where first_name = 'Bobbo';
create temp table ids as select first_name n, id from profiles; grant select on ids to authenticated, anon;
create function as_user(p text) returns void language sql as $$ select set_config('request.jwt.claim.sub', (select id::text from ids where n = p), false) $$;
create function pid(p text) returns uuid language sql as $$ select id from ids where n = p $$;
grant execute on function as_user(text), pid(text) to authenticated, anon;
select as_user('Leader'), pay_set_visibility(true, '{}');
create function pagamenti() returns table (da text, a text, cents int, stato text) language sql security definer as $$
  select (select n from ids where id = from_id), (select n from ids where id = to_id), amount_cents, status from pay_settlements order by id $$;
grant execute on function pagamenti() to authenticated;
create function piano() returns table (da text, a text, cents bigint) language sql security definer as $$
  select (select n from ids where id = from_id), (select n from ids where id = to_id), amount_cents from pay_plan() order by 1 $$;
grant execute on function piano() to authenticated;

\echo '--- 1) il caso di stamattina: campo di Riccardo; Bobbo «Ho pagato» 3 €, Riccardo «Ricevuti» 3 € da Bobbo → un solo pagamento, confermato'
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), array[pid('Riccardo'), pid('Bobbo'), pid('Maurizio')]) is not null as campo;
select as_user('Bobbo'), pay_mark_paid(pid('Riccardo'), 300, 'paypal') is not null as ho_pagato;
select as_user('Riccardo'), pay_mark_paid(pid('Riccardo'), 300, 'paypal', pid('Bobbo')) = (select id from pay_settlements where from_id = pid('Bobbo')) as conferma_quello_in_attesa;
select * from pagamenti();
select * from piano();
\echo '    poi Riccardo tocca anche «Ricevuto» sul pagamento di Bobbo: nessun errore, niente di nuovo'
select as_user('Riccardo'), pay_decide((select id from pay_settlements where from_id = pid('Bobbo')), true);
select count(*) as pagamenti_di_bobbo from pay_settlements where from_id = pid('Bobbo');
select title from notifications where user_id = pid('Bobbo') and kind = 'pay_confirmed';

\echo '--- 2) chi riceve scrive di più: Maurizio «Ho pagato» 1 €, Riccardo «Ricevuti» 3 € → confermato 1 € + 2 € in più'
select as_user('Maurizio'), pay_mark_paid(pid('Riccardo'), 100, 'cash') is not null as ho_pagato;
select as_user('Riccardo'), pay_mark_paid(pid('Riccardo'), 300, 'cash', pid('Maurizio')) is not null as ricevuti;
select * from pagamenti() where da = 'Maurizio';
select count(*) as pagamenti_da_fare from pay_plan();

\echo '--- 3) il Leader che segna per altri fa lo stesso; chi riceve scrive di meno → vale quello in attesa'
select as_user('Riccardo'), pay_add_expense('Pizza', 600, pid('Riccardo'), array[pid('Riccardo'), pid('Bobbo')]) is not null as pizza;
select as_user('Bobbo'), pay_mark_paid(pid('Riccardo'), 300, 'cash') is not null as ho_pagato;
select as_user('Leader'), pay_mark_paid(pid('Riccardo'), 200, 'cash', pid('Bobbo')) is not null as leader_segna;
select * from pagamenti() where da = 'Bobbo';
select count(*) as pagamenti_da_fare from pay_plan();

\echo '--- 4) senza «Ho pagato» in attesa tutto come prima; rifiutare un pagamento già confermato resta un errore (atteso 1 errore)'
select as_user('Riccardo'), pay_add_expense('Birre', 400, pid('Riccardo'), array[pid('Riccardo'), pid('Maurizio')]) is not null as birre;
select as_user('Riccardo'), pay_mark_paid(pid('Riccardo'), 200, 'cash', pid('Maurizio')) is not null as ricevuti;
select * from pagamenti() where da = 'Maurizio';
\set ON_ERROR_STOP 0
select as_user('Riccardo'), pay_decide((select max(id) from pay_settlements), false);
\set ON_ERROR_STOP 1
select count(*) as pagamenti_da_fare from pay_plan();
