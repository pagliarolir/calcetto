\set ON_ERROR_STOP 1
\pset footer off
-- Conti spiegati (migrazione 74), seconda parte: ordine delle spese, arrotondamenti, chi paga senza giocare, ospiti,
-- dati di pagamento / IBAN / promemoria con i debiti girati, cartellini con i debiti girati, spese che non c'entrano,
-- importi grandi, tempi, tutti i casi possibili tra 4 persone, un anno di partite simulato.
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
insert into achievements (number, name) values (11, 'Sticker segreto') on conflict (number) do nothing;
create function plan() returns table (da text, a text, cents bigint, pezzi text) language sql security definer as $$
  select (select n from ids where id = t.from_id), (select n from ids where id = t.to_id), t.amount_cents,
    (select string_agg((p->>'amount_cents') || case when jsonb_array_length(p->'via') > 0
       then ' via ' || (select string_agg((select n from ids where id = v::uuid), '>') from jsonb_array_elements_text(p->'via') v)
       else ' diretti' end, ' + ')
     from jsonb_array_elements(t.parts) p)
  from pay_plan() t order by 1, 2 $$;
create function plan_json() returns jsonb language sql security definer as $$
  select coalesce(jsonb_agg(to_jsonb(p) order by from_id, to_id), '[]') from pay_plan() p $$;
create function clean() returns void language sql security definer as $$
  delete from pay_card_checks where true; delete from pay_cards where true;
  delete from pay_settlements where true; delete from pay_shares where true; delete from pay_expenses where true $$;
-- spesa scritta direttamente: chi ha pagato, quanto a testa, chi ha una quota (senza avvisi né controlli)
create function spesa(p_payer uuid, p_each int, p_who uuid[], p_title text default 'S') returns bigint language plpgsql as $$
declare e bigint;
begin
  if coalesce(cardinality(p_who), 0) = 0 then return null; end if;
  insert into pay_expenses (title, amount_cents, payer_id) values (p_title, p_each * cardinality(p_who), p_payer) returning id into e;
  insert into pay_shares (expense_id, user_id, amount_cents) select e, u, p_each from unnest(p_who) u;
  return e;
end $$;
\ir pay_plan_check.sql

\echo '--- 1) l''ordine delle spese non conta: stesse spese inserite al contrario → stesso piano'
do $$ declare a jsonb; b jsonb; r record; ppl uuid[] := (select array_agg(id order by n) from ids); g int;
begin
  perform setseed(0.11);
  create temp table sp (k int, payer uuid, each_c int, who uuid[]);
  for g in 1 .. 25 loop
    insert into sp values (g, ppl[1 + floor(random() * 11)::int], 100 + floor(random() * 500)::int,
                           array(select p from unnest(ppl) p where random() < 0.4));
  end loop;
  delete from sp where cardinality(who) = 0;
  for r in select * from sp order by k loop perform spesa(r.payer, r.each_c, r.who); end loop;
  a := plan_json();
  perform clean();
  for r in select * from sp order by k desc loop perform spesa(r.payer, r.each_c, r.who); end loop;
  b := plan_json();
  if a is distinct from b then raise exception 'l''ordine delle spese cambia il piano'; end if;
  perform plan_check();
  drop table sp;
end $$;
select 'stesso piano' as esito;

\echo '--- 2) arrotondamenti: 10 € tra Ale, Toni e Ste pagati da Ale → Toni e Ste danno 3,34 € ciascuno, Ale ci mette 3,32 €'
select clean();
select as_user('Ale'), pay_add_expense('Pizza', 1000, pid('Ale'), pids(array['Ale', 'Toni', 'Ste'])) is not null;
select * from plan();
select (select n from ids where id = user_id) chi, net_cents from pay_balances() order by 1;
select plan_check();

\echo '--- 3) chi anticipa senza giocare: Toni paga 30 € per gli altri 10 → 3 € a testa a Toni, Toni nessuna quota'
select clean();
select as_user('Toni'), pay_add_expense('Campo', 3000, pid('Toni'), pids(array['Leader', 'Bobbo', 'Riccardo', 'Marco', 'Luca', 'Gianni', 'Paolo', 'Ste', 'Fede', 'Ale'])) is not null;
select count(*) as pagamenti, sum(cents) as totale, bool_and(a = 'Toni' and cents = 300) as tutti_3_a_toni from plan();
select plan_check();

\echo '--- 4) ospite senza account: entra nel piano come gli altri, il Leader segna per lui'
select clean();
select as_user('Leader'), create_guest('Ospite') as g \gset
insert into ids values ('Ospite', :'g');
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Ospite', 'Marco'])) is not null;
select * from plan();
select as_user('Leader'), pay_mark_paid(pid('Riccardo'), 300, 'cash', pid('Ospite')) is not null as leader_segna;
select * from plan();
select plan_check();

\echo '--- 5) debiti girati: Marco dà 6 € a Riccardo (3 suoi, 3 via Bobbo). Dati di pagamento, IBAN e promemoria seguono il piano'
select clean();
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo'])) is not null;
select as_user('Riccardo'), pay_save_methods('RiccardoP', 'IT60X0542811101000000123456', 'Riccardo');
select as_user('Bobbo'), pay_save_methods('BobboP', null, null);
select * from plan();
select as_user('Marco');
select (select string_agg((select n from ids where id = (m->>'user_id')::uuid), ', ' order by m->>'user_id') from jsonb_array_elements(pay_overview()->'methods') m) as dati_visti_da_marco;
select pay_reveal_iban(pid('Riccardo')) = 'IT60X0542811101000000123456' as marco_copia_iban_di_riccardo;
select as_user('Bobbo');
select (select string_agg((select n from ids where id = (m->>'user_id')::uuid), ', ') from jsonb_array_elements(pay_overview()->'methods') m) as dati_visti_da_bobbo;
select as_user('Riccardo'), pay_remind(pid('Marco')) in ('sent', 'early') as riccardo_ricorda_a_marco;
\echo '    attesi 2 errori: Bobbo non deve pagare nessuno (niente IBAN da copiare) e Marco non deve più niente a Bobbo (niente promemoria)'
\set ON_ERROR_STOP 0
select as_user('Bobbo'), pay_reveal_iban(pid('Riccardo'));
select as_user('Bobbo'), pay_remind(pid('Marco'));
\set ON_ERROR_STOP 1

\echo '--- 6) cartellini con un debito girato: campo di Riccardo (partita di 2 giorni fa), pizza di Bobbo.'
\echo '       Bobbo deve il campo ma Marco paga Riccardo al posto suo → niente cartellino a Bobbo; giallo a Marco, tolto quando paga'
select clean();
insert into matches (starts_at, nominal_date) values (now() - interval '2 days', (now() - interval '2 days')::date);
create function mt() returns uuid language sql as $$ select id from matches where starts_at < now() order by starts_at desc limit 1 $$;
grant execute on function mt() to authenticated;
select as_user('Riccardo'), pay_add_expense('Campo', 900, pid('Riccardo'), pids(array['Riccardo', 'Marco', 'Bobbo']), mt()) is not null;
update pay_expenses e set created_at = x.starts_at + interval '1 hour' from matches x where x.id = e.match_id;   -- inserito la sera della partita
select as_user('Bobbo'), pay_add_expense('Pizza', 600, pid('Bobbo'), pids(array['Bobbo', 'Marco'])) is not null;
select * from plan();
select (select n from ids where id = u) chi, pay_field_debt(u) as debito_campo from unnest(pids(array['Bobbo', 'Marco'])) u order by 1;
select pay_cards_tick();
select (select n from ids where id = user_id) chi, color from pay_cards where cleared_at is null order by 1;
select as_user('Riccardo'), pay_mark_paid(pid('Riccardo'), 600, 'cash', pid('Marco')) is not null as riccardo_segna_ricevuti;
select count(*) as cartellini_attivi from pay_cards where cleared_at is null;
select count(*) as pagamenti_rimasti from plan();
do $$ begin
  if exists (select 1 from pay_cards where user_id = pid('Bobbo')) then raise exception 'Bobbo non doveva avere il cartellino'; end if;
  if not exists (select 1 from pay_cards where user_id = pid('Marco')) then raise exception 'Marco doveva avere il giallo'; end if;
  if exists (select 1 from pay_cards where cleared_at is null) then raise exception 'il giallo di Marco doveva essere tolto'; end if;
end $$;

\echo '--- 7) una spesa che non c''entra non cambia i pagamenti degli altri (aggiunge solo i suoi)'
select clean();
do $$ declare ppl uuid[] := pids(array['Leader', 'Bobbo', 'Riccardo', 'Marco', 'Luca', 'Gianni', 'Paolo']); g int; a jsonb; b jsonb;
begin
  perform setseed(0.23);
  for g in 1 .. 15 loop
    perform spesa(ppl[1 + floor(random() * 7)::int], 100 + floor(random() * 400)::int, array(select p from unnest(ppl) p where random() < 0.5));
  end loop;
  a := plan_json();
  perform spesa(pid('Ale'), 500, pids(array['Ale', 'Toni', 'Fede']));
  select coalesce(jsonb_agg(to_jsonb(p) order by from_id, to_id), '[]') into b from pay_plan() p where p.to_id <> pid('Ale');
  if a is distinct from b then raise exception 'una spesa tra altre persone ha cambiato il piano'; end if;
  perform plan_check();
end $$;
select 'piano degli altri invariato' as esito;

\echo '--- 8) importi grandi: 100.000 € tra 2 (il massimo di una spesa) e tanti centesimi'
select clean();
select as_user('Luca'), pay_add_expense('Grande', 10000000, pid('Luca'), pids(array['Luca', 'Gianni'])) is not null;
select as_user('Gianni'), pay_add_expense('Piccola', 1, pid('Gianni'), pids(array['Gianni', 'Luca', 'Paolo'])) is not null;
select * from plan();
select plan_check();

\echo '--- 9) tempi: 30 persone, 120 spese, 60 pagamenti a caso → il piano e la pagina sotto i 2 secondi'
select clean();
insert into auth.users (email, raw_user_meta_data) select 'x' || g || '@x.it', jsonb_build_object('first_name', 'X' || g) from generate_series(1, 19) g;
insert into ids select first_name, id from profiles where first_name like 'X%';
do $$ declare ppl uuid[] := (select array_agg(id) from profiles where not guest); g int; a uuid; b uuid; t0 timestamptz; ms numeric;
begin
  perform setseed(0.37);
  for g in 1 .. 120 loop
    perform spesa(ppl[1 + floor(random() * cardinality(ppl))::int], 300, array(select p from unnest(ppl) p order by random() limit 2 + floor(random() * 9)::int));
  end loop;
  for g in 1 .. 60 loop
    a := ppl[1 + floor(random() * cardinality(ppl))::int]; b := ppl[1 + floor(random() * cardinality(ppl))::int];
    continue when a = b;
    insert into pay_settlements (from_id, to_id, amount_cents, method, status) values (a, b, 100 + floor(random() * 3000)::int, 'cash', 'confirmed');
  end loop;
  t0 := clock_timestamp(); perform count(*) from pay_plan(); ms := extract(epoch from clock_timestamp() - t0) * 1000;
  raise notice 'piano: % ms', round(ms);
  if ms > 2000 then raise exception 'piano troppo lento: % ms', round(ms); end if;
  perform set_config('request.jwt.claim.sub', pid('Bobbo')::text, false);
  t0 := clock_timestamp(); perform pay_overview(); ms := extract(epoch from clock_timestamp() - t0) * 1000;
  raise notice 'pagina: % ms', round(ms);
  if ms > 2000 then raise exception 'pagina troppo lenta: % ms', round(ms); end if;
  perform plan_check();
end $$;
select 'tempi ok' as esito;

\echo '--- 10) tutti i casi tra 4 persone: per ogni coppia «A deve a B», «B deve ad A» o niente (729 casi), importi diversi per coppia'
select clean();
do $$ declare ppl uuid[] := pids(array['Bobbo', 'Riccardo', 'Marco', 'Luca']); pr int[][] := array[[1,2],[1,3],[1,4],[2,3],[2,4],[3,4]];
  c int; k int; st int; a uuid; b uuid; n int := 0; zero int := 0;
begin
  for c in 0 .. 728 loop
    delete from pay_shares where true; delete from pay_expenses where true;
    for k in 1 .. 6 loop
      st := (c / (3 ^ (k - 1))::int) % 3;
      continue when st = 0;
      a := ppl[pr[k][1]]; b := ppl[pr[k][2]];
      -- st 1: a deve a b; st 2: b deve ad a
      if st = 1 then perform spesa(b, 100 * k, array[a]); else perform spesa(a, 100 * k, array[b]); end if;
    end loop;
    perform plan_check();
    n := n + 1;
    if not exists (select 1 from pay_balances()) and exists (select 1 from pay_plan()) then raise exception 'tutti in pari ma restano pagamenti (caso %)', c; end if;
    if not exists (select 1 from pay_plan()) then zero := zero + 1; end if;
  end loop;
  raise notice 'casi controllati: %, senza pagamenti: %', n, zero;
end $$;
select 'tutti i casi ok' as esito;

\echo '--- 11) un anno di partite (52 settimane, 18 giocatori): campo diviso tra 10, a volte extra; ogni settimana il 70% paga'
\echo '        quello che il piano gli dice, un po'' di «Ho pagato» restano in attesa o vengono rifiutati. Il piano torna ogni settimana'
select clean();
create function old_transfers() returns table (from_id uuid, to_id uuid, amount_cents bigint)
language plpgsql stable as $$
declare cr uuid[]; crv bigint[]; db uuid[]; dbv bigint[]; i int := 1; j int := 1; m bigint;
begin
  select coalesce(array_agg(b.user_id order by b.net_cents desc, b.user_id), '{}'), coalesce(array_agg(b.net_cents order by b.net_cents desc, b.user_id), '{}')
    into cr, crv from pay_balances() b where b.net_cents > 0;
  select coalesce(array_agg(b.user_id order by b.net_cents, b.user_id), '{}'), coalesce(array_agg(-b.net_cents order by b.net_cents, b.user_id), '{}')
    into db, dbv from pay_balances() b where b.net_cents < 0;
  while i <= coalesce(array_length(cr, 1), 0) and j <= coalesce(array_length(db, 1), 0) loop
    m := least(crv[i], dbv[j]);
    from_id := db[j]; to_id := cr[i]; amount_cents := m; return next;
    crv[i] := crv[i] - m; dbv[j] := dbv[j] - m;
    if crv[i] = 0 then i := i + 1; end if;
    if dbv[j] = 0 then j := j + 1; end if;
  end loop;
end $$;
do $$ declare ppl uuid[] := (select array_agg(id order by n) from ids where n <> 'Ospite' limit 18); w int; e uuid; who uuid[]; t record;
  nn int := 0; no int := 0; strange int := 0; maxn int := 0;
begin
  ppl := ppl[1:18];
  perform setseed(0.5);
  for w in 1 .. 52 loop
    e := ppl[case when random() < 0.8 then 1 + floor(random() * 3)::int else 1 + floor(random() * 18)::int end];
    who := array(select p from unnest(ppl) p order by random() limit 10);
    perform spesa(e, 300, who, 'Campo ' || w);
    if random() < 0.3 then perform spesa(ppl[1 + floor(random() * 18)::int], 400, array(select p from unnest(ppl) p order by random() limit 5), 'Extra ' || w); end if;
    perform plan_check();
    nn := nn + (select count(*) from pay_plan()); no := no + (select count(*) from old_transfers());
    maxn := greatest(maxn, (select count(*) from pay_plan())::int);
    -- col vecchio calcolo: pagamenti tra persone che non hanno mai avuto una spesa in comune
    strange := strange + (select count(*) from old_transfers() o where not exists (
      select 1 from pay_shares s join pay_expenses x on x.id = s.expense_id where x.deleted_at is null
        and ((s.user_id = o.from_id and x.payer_id = o.to_id) or (s.user_id = o.to_id and x.payer_id = o.from_id))));
    for t in select * from pay_plan() loop
      if random() < 0.7 then
        insert into pay_settlements (from_id, to_id, amount_cents, method, status)
        values (t.from_id, t.to_id, t.amount_cents, 'cash', (array['confirmed', 'confirmed', 'confirmed', 'confirmed', 'pending', 'rejected'])[1 + floor(random() * 6)::int]);
      end if;
    end loop;
    -- le conferme in attesa della settimana prima arrivano
    update pay_settlements set status = 'confirmed' where status = 'pending' and random() < 0.8;
  end loop;
  raise notice 'pagamenti da fare in media a settimana: nuovo %, vecchio %; al massimo %; col vecchio, pagamenti tra chi non aveva spese in comune: %',
    round(nn / 52.0, 1), round(no / 52.0, 1), maxn, strange;
end $$;
select 'un anno ok' as esito;
\echo '    alla fine tutti pagano quello che il piano dice: nessuno deve più niente'
do $$ declare t record; begin
  update pay_settlements set status = 'confirmed' where status = 'pending';
  for t in select * from pay_plan() loop
    insert into pay_settlements (from_id, to_id, amount_cents, method, status) values (t.from_id, t.to_id, t.amount_cents, 'cash', 'confirmed');
  end loop;
end $$;
select count(*) as pagamenti_rimasti, (select count(*) from pay_balances()) as saldi_non_zero from pay_plan();

\echo '--- 12) il giorno del passaggio: 26 settimane pagate col vecchio calcolo (anche a chi non c''entrava), un po'' in attesa,'
\echo '        poi arriva il nuovo piano: torna con i saldi, ogni pezzo si spiega, e pagandolo si chiude tutto'
select clean();
do $$ declare ppl uuid[] := (select array_agg(id order by n) from ids where n <> 'Ospite'); w int; t record; nold int; nnew int; nvia int;
begin
  ppl := ppl[1:18];
  perform setseed(0.21);
  for w in 1 .. 26 loop
    perform spesa(ppl[case when random() < 0.8 then 1 + floor(random() * 3)::int else 1 + floor(random() * 18)::int end], 300,
                  array(select p from unnest(ppl) p order by random() limit 10), 'Campo ' || w);
    for t in select * from old_transfers() loop
      if random() < 0.6 then
        insert into pay_settlements (from_id, to_id, amount_cents, method, status)
        values (t.from_id, t.to_id, t.amount_cents, 'cash', (array['confirmed', 'confirmed', 'confirmed', 'pending'])[1 + floor(random() * 4)::int]);
      end if;
    end loop;
    update pay_settlements set status = 'confirmed' where status = 'pending' and random() < 0.7;
  end loop;
  -- il passaggio: stesso archivio, nuovo calcolo
  perform plan_check();
  nold := (select count(*) from old_transfers());
  select count(*), count(*) filter (where exists (select 1 from jsonb_array_elements(parts) p where jsonb_array_length(p->'via') > 0))
    into nnew, nvia from pay_plan();
  raise notice 'al passaggio: vecchio % pagamenti, nuovo % (di cui % con una persona in mezzo)', nold, nnew, nvia;
  -- chi ha un «Ho pagato» in attesa lo vede ancora sulla riga giusta se la coppia è nel piano; poi tutti confermano e pagano il piano
  update pay_settlements set status = 'confirmed' where status = 'pending';
  perform plan_check();
  for t in select * from pay_plan() loop
    insert into pay_settlements (from_id, to_id, amount_cents, method, status) values (t.from_id, t.to_id, t.amount_cents, 'cash', 'confirmed');
  end loop;
  if exists (select 1 from pay_plan()) or exists (select 1 from pay_balances()) then raise exception 'dopo il passaggio restano debiti'; end if;
end $$;
select 'passaggio ok' as esito;
