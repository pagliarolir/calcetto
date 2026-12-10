\set ON_ERROR_STOP 1
\pset footer off
-- Conti spiegati (migrazione 74): debiti semplificati solo lungo debiti veri, con i pezzi di ogni importo unito,
-- visibili a tutti; conferme, rifiuti, pagamenti in eccesso, spese tolte; simulazione casuale con i controlli.
insert into auth.users (email, raw_user_meta_data)
select lower(n) || '@x.it', jsonb_build_object('first_name', n)
from unnest(array['Leader', 'Bobbo', 'Riccardo', 'Marco', 'Luca', 'Gianni', 'Paolo', 'Ste', 'Fede', 'Ale', 'Toni']) n;
update profiles set nickname = 'Bobbo' where first_name = 'Bobbo';
create temp table ids as select first_name n, id from profiles; grant select on ids to authenticated, anon;
create function as_user(p text) returns void language sql as $$ select set_config('request.jwt.claim.sub', (select id::text from ids where n = p), false) $$;
create function pid(p text) returns uuid language sql as $$ select id from ids where n = p $$;
create function pids(p text[]) returns uuid[] language sql as $$ select array_agg(id) from ids where n = any (p) $$;
grant execute on function as_user(text), pid(text), pids(text[]) to authenticated, anon;
select as_user('Leader'), pay_set_visibility(true, '{}');
-- il piano in chiaro: chi, a chi, quanto e i pezzi («diretti» o «via» chi sta in mezzo)
create function plan() returns table (da text, a text, cents bigint, pezzi text) language sql security definer as $$
  select (select n from ids where id = t.from_id), (select n from ids where id = t.to_id), t.amount_cents,
    (select string_agg((p->>'amount_cents') || case when jsonb_array_length(p->'via') > 0
       then ' via ' || (select string_agg((select n from ids where id = v::uuid), '>' order by o) from jsonb_array_elements_text(p->'via') with ordinality q(v, o))
       else ' diretti' end, ' + ')
     from jsonb_array_elements(t.parts) p)
  from pay_plan() t order by 1, 2 $$;
grant execute on function plan() to authenticated;
create function clean() returns void language sql security definer as $$
  delete from pay_settlements where true; delete from pay_shares where true; delete from pay_expenses where true $$;

\ir pay_plan_check.sql

\echo '--- 1) esempio del proprietario: Marco deve 3 € a Bobbo e 3 € a Riccardo, Bobbo deve 3 € a Riccardo → Marco dà 6 € a Riccardo, 3 diretti e 3 via Bobbo'
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo'])) is not null;
select * from plan();
select plan_check();

\echo '--- 2) il caso di Bobbo: due campi da 30 € tra gli stessi 10, il primo pagato da Bobbo, il secondo da Riccardo.'
\echo '       Prima: 4 pagavano 6 € a Bobbo e 4 a Riccardo, a caso. Ora: ognuno 3 € a chi ha pagato il suo campo;'
\echo '       i 3 € tra Bobbo e Riccardo si annullano (Bobbo non deve niente, Riccardo neanche)'
select clean();
select as_user('Bobbo'), pay_add_expense('Campo 3/12', 3000, pid('Bobbo'), pids(array['Bobbo', 'Riccardo', 'Marco', 'Luca', 'Gianni', 'Paolo', 'Ste', 'Fede', 'Ale', 'Toni'])) is not null;
select as_user('Riccardo'), pay_add_expense('Campo 10/12', 3000, pid('Riccardo'), pids(array['Bobbo', 'Riccardo', 'Marco', 'Luca', 'Gianni', 'Paolo', 'Ste', 'Fede', 'Ale', 'Toni'])) is not null;
select count(*) as pagamenti, count(*) filter (where cents = 300) as da_3_euro, count(*) filter (where 'Bobbo' in (da, a) and 'Riccardo' in (da, a)) as tra_bobbo_e_riccardo from plan();
select plan_check();

\echo '--- 3) debiti senza legami: Luca deve a Gianni, Paolo a Ste (stessi importi). Prima si potevano incrociare; ora no'
select clean();
select as_user('Gianni'), pay_add_expense('Birre', 400, pid('Gianni'), pids(array['Gianni', 'Luca'])) is not null;
select as_user('Ste'), pay_add_expense('Panini', 400, pid('Ste'), pids(array['Ste', 'Paolo'])) is not null;
select * from plan();

\echo '--- 4) giro chiuso: Marco deve a Luca, Luca a Gianni, Gianni a Marco, 5 € ciascuno → nessuno paga niente'
select clean();
select as_user('Luca'), pay_add_expense('A', 1000, pid('Luca'), pids(array['Luca', 'Marco'])) is not null;
select as_user('Gianni'), pay_add_expense('B', 1000, pid('Gianni'), pids(array['Gianni', 'Luca'])) is not null;
select as_user('Marco'), pay_add_expense('C', 1000, pid('Marco'), pids(array['Marco', 'Gianni'])) is not null;
select count(*) as pagamenti from plan();
select plan_check();

\echo '--- 5) catena: Ale deve 4 € a Fede, Fede 4 € a Toni, Toni 4 € a Ste → al massimo uno in mezzo: due pagamenti, non uno via due persone'
select clean();
select as_user('Fede'), pay_add_expense('A', 800, pid('Fede'), pids(array['Fede', 'Ale'])) is not null;
select as_user('Toni'), pay_add_expense('B', 800, pid('Toni'), pids(array['Toni', 'Fede'])) is not null;
select as_user('Ste'), pay_add_expense('C', 800, pid('Ste'), pids(array['Ste', 'Toni'])) is not null;
select * from plan();
select plan_check();

\echo '--- 6) conferme: di nuovo l''esempio 1. Marco segna «Ho pagato» 6 € a Riccardo: in attesa, il piano non cambia e tutti vedono 6 € in attesa'
select clean();
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo'])) is not null;
select as_user('Marco'), pay_mark_paid(pid('Riccardo'), 600, 'paypal') as s1 \gset
select * from plan();
set role authenticated;
select as_user('Luca');
select (select n from ids where id = (t->>'from_id')::uuid) da, (select n from ids where id = (t->>'to_id')::uuid) a, t->>'amount_cents' cents,
       t->>'pending_cents' in_attesa, jsonb_array_length(t->'parts') pezzi
from jsonb_array_elements(pay_overview()->'transfers') t;
reset role;
\echo '    Riccardo dice «Non ricevuto»: il piano resta, niente più in attesa'
set role authenticated; select as_user('Riccardo'), pay_decide(:s1, false); reset role;
select * from plan();
select as_user('Luca');
select (pay_overview()->'transfers'->0->>'pending_cents') as in_attesa;
\echo '    Marco lo risegna, Riccardo conferma: nessuno deve più niente (neanche Marco a Bobbo, né Bobbo a Riccardo)'
select as_user('Marco'), pay_mark_paid(pid('Riccardo'), 600, 'paypal') as s2 \gset
set role authenticated; select as_user('Riccardo'), pay_decide(:s2, true); reset role;
select count(*) as pagamenti_rimasti from plan();
select as_user('Marco');
select pay_overview()->>'balance_cents' as saldo_marco;
select plan_check();

\echo '--- 7) pagato troppo: Gianni deve 3 € a Paolo e gliene dà 10 (Paolo lo segna «Ricevuti») → Paolo restituisce 7 €'
select clean();
select as_user('Paolo'), pay_add_expense('Caffè', 600, pid('Paolo'), pids(array['Paolo', 'Gianni'])) is not null;
select as_user('Paolo'), pay_mark_paid(pid('Paolo'), 1000, 'cash', pid('Gianni')) is not null;
select * from plan();
select plan_check();

\echo '--- 8) pagato la persona «sbagliata»: Marco ha pagato 3 € a Bobbo (come diceva il piano prima di una nuova spesa) → torna comunque'
select clean();
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select as_user('Bobbo'), pay_mark_paid(pid('Bobbo'), 300, 'cash', pid('Marco')) is not null;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo'])) is not null;
select * from plan();
select plan_check();

\echo '--- 9) spesa tolta: torna il piano di prima'
select as_user('Riccardo'), pay_delete_expense((select id from pay_expenses where title = 'Campo'));
select * from plan();
select plan_check();

\echo '--- 10) chi vede cosa: Luca (non c''entra) vede tutti i pagamenti da fare ma non le spese, i pagamenti e i dati degli altri;'
\echo '        segnare per altri resta del Leader (atteso 1 errore); il promemoria e l''IBAN da copiare seguono il nuovo piano'
select clean();
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo'])) is not null;
select as_user('Riccardo'), pay_save_methods('RiccardoP', 'IT60X0542811101000000123456', 'Riccardo');
select as_user('Marco'), pay_mark_paid(pid('Riccardo'), 100, 'cash') is not null;
set role authenticated;
select as_user('Luca');
select jsonb_array_length(o->'transfers') as pagamenti_visti, jsonb_array_length(o->'expenses') as spese_viste,
       jsonb_array_length(o->'pending') as in_attesa_visti, jsonb_array_length(o->'methods') as dati_visti
from (select pay_overview() o) x;
\set ON_ERROR_STOP 0
select pay_mark_paid(pid('Riccardo'), 600, 'cash', pid('Marco'));
\set ON_ERROR_STOP 1
select as_user('Marco'), pay_reveal_iban(pid('Riccardo')) as marco_copia_iban;
select as_user('Riccardo'), pay_remind(pid('Marco')) in ('sent', 'early', 'already') as promemoria_ok;
reset role;

\echo '--- 11) simulazione: 600 giri casuali di spese, quote, pagamenti (confermati, in attesa, rifiutati, anche in eccesso) e spese tolte'
do $$
declare g int; e bigint; who uuid[]; payer uuid; cnt int; c int; ppl uuid[] := (select array_agg(id order by n) from ids);
  a uuid; b uuid; st text; total int := 0; maxtr int := 0;
begin
  perform setseed(0.42);
  for g in 1 .. 600 loop
    -- ogni 40 giri si riparte da zero
    if g % 40 = 1 then delete from pay_settlements where true; delete from pay_shares where true; delete from pay_expenses where true; end if;
    if random() < 0.6 then
      payer := ppl[1 + floor(random() * cardinality(ppl))::int];
      who := array(select p from unnest(ppl) p where random() < 0.5 or p = payer);
      if random() < 0.3 then who := array_remove(who, payer); end if;   -- chi anticipa senza giocare
      cnt := cardinality(who);
      continue when cnt = 0;
      insert into pay_expenses (title, amount_cents, payer_id) values ('S' || g, 100 + floor(random() * 4000)::int, payer) returning id into e;
      c := ((select amount_cents from pay_expenses where id = e) + cnt - 1) / cnt;
      insert into pay_shares (expense_id, user_id, amount_cents) select e, p, c from unnest(who) p;
    elsif random() < 0.85 then
      a := ppl[1 + floor(random() * cardinality(ppl))::int];
      b := ppl[1 + floor(random() * cardinality(ppl))::int];
      continue when a = b;
      st := (array['confirmed', 'confirmed', 'pending', 'rejected'])[1 + floor(random() * 4)::int];
      -- di solito l'importo del piano, a volte un importo qualsiasi (anche in eccesso)
      insert into pay_settlements (from_id, to_id, amount_cents, method, status)
      values (a, b, coalesce((select amount_cents from pay_plan() where from_id = a and to_id = b and random() < 0.7), 50 + floor(random() * 2000)::int), 'cash', st);
    else
      update pay_expenses set deleted_at = now() where id = (select id from pay_expenses where deleted_at is null order by random() limit 1);
    end if;
    perform plan_check();
    total := total + 1;
    maxtr := greatest(maxtr, (select count(*) from pay_plan())::int);
  end loop;
  raise notice 'giri controllati: %, al massimo % pagamenti da fare', total, maxtr;
end $$;
select 'simulazione ok' as esito;

\echo '--- 12) pagare il piano chiude tutto: dopo la simulazione ognuno paga ciò che il piano dice, confermato → nessun debito'
do $$ declare t record; begin
  for t in select * from pay_plan() loop
    insert into pay_settlements (from_id, to_id, amount_cents, method, status) values (t.from_id, t.to_id, t.amount_cents, 'cash', 'confirmed');
  end loop;
end $$;
select count(*) as pagamenti_rimasti, (select count(*) from pay_balances()) as saldi_non_zero from pay_plan();
