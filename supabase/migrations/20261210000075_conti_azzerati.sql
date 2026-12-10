-- Conti azzerati: si riparte da zero (scelta del proprietario, 10/12/2026, dopo aver chiarito i conti con tutti a voce).
-- Il taglio è il momento in cui la migrazione viene applicata: tutte le spese e tutti i pagamenti fino ad allora.
--
-- Niente si cancella: le spese di prima del taglio vanno nel cestino (deleted_at, come «Togli la spesa» ma senza avvisi)
-- e i pagamenti di prima diventano 'archived'. Così saldi, piano, cartellini e liste non li contano più.
-- Quale data conta: per una spesa con partita la data della partita, altrimenti quando è stata inserita;
-- per un pagamento quando è stato segnato. Ogni azzeramento resta in pay_resets con le righe toccate,
-- per poterlo annullare a mano.

-- 1) il nuovo stato dei pagamenti
alter table public.pay_settlements drop constraint if exists pay_settlements_status_check;
alter table public.pay_settlements add constraint pay_settlements_status_check
  check (status in ('pending', 'confirmed', 'rejected', 'archived'));

-- 2) registro degli azzeramenti
create table public.pay_resets (
  id           bigint generated always as identity primary key,
  cut_at       timestamptz not null,
  done_at      timestamptz not null default now(),
  expenses     bigint[] not null default '{}',
  settlements  jsonb not null default '[]',   -- [{id, status}] con lo stato di prima
  cards        bigint[] not null default '{}'
);
alter table public.pay_resets enable row level security;
revoke all on public.pay_resets from anon, authenticated;
grant select, insert, update, delete on public.pay_resets to service_role;

-- 3) l'azzeramento (interno: lo chiama solo questa migrazione, o il proprietario dal SQL Editor)
create or replace function public.pay_reset_before(p_cut timestamptz) returns jsonb
language plpgsql security definer set search_path = public as $$
declare ex bigint[]; st jsonb; cd bigint[] := '{}'; u uuid; ids bigint[]; was_red boolean;
begin
  with x as (
    update pay_expenses e set deleted_at = now()
    where e.deleted_at is null
      and coalesce((select m.starts_at from matches m where m.id = e.match_id), e.created_at) < p_cut
    returning e.id)
  select coalesce(array_agg(id order by id), '{}') into ex from x;

  with old as (select id, status from pay_settlements where created_at < p_cut and status <> 'archived' for update),
  x as (update pay_settlements s set status = 'archived' from old where s.id = old.id returning old.id, old.status)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status) order by id), '[]') into st from x;

  -- le partite di prima non aspettano più conferme per i cartellini
  update pay_card_checks k set waiting = '{}'
  where cardinality(k.waiting) > 0 and exists (select 1 from matches m where m.id = k.match_id and m.starts_at < p_cut);

  -- cartellini di chi ora non deve più niente del campo: tolti, con la punizione, e un avviso che dice perché
  for u in select distinct user_id from pay_cards where cleared_at is null loop
    continue when pay_field_debt(u, false) > 0;
    select array_agg(id), bool_or(color = 'red') into ids, was_red from pay_cards where user_id = u and cleared_at is null;
    update punishments set revoked_at = now()
     where revoked_at is null and id in (select punishment_id from pay_cards where id = any (ids) and punishment_id is not null);
    update pay_cards set cleared_at = now() where id = any (ids);
    cd := cd || ids;
    perform notify(array[u], 'pay_card_cleared', 'Conti azzerati',
      'I conti di prima del ' || to_char(p_cut at time zone 'Europe/Rome', 'FMDD/FMMM') || ' sono stati azzerati: '
      || case when was_red then 'la punizione è finita.' else 'il cartellino giallo è tolto.' end, '/pagamenti');
  end loop;

  insert into pay_resets (cut_at, expenses, settlements, cards) values (p_cut, ex, st, cd);
  return jsonb_build_object('spese', cardinality(ex), 'pagamenti', jsonb_array_length(st), 'cartellini', cardinality(cd));
end $$;
revoke execute on function public.pay_reset_before(timestamptz) from public, anon, authenticated;

-- 4) i pagamenti archiviati non sono «pagamenti fatti»: fuori dallo storico (il resto come nella migrazione 74)
create or replace function public.pay_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid(); boss boolean := has_leader_powers(auth.uid()); tr jsonb; people uuid[];
  cleared timestamptz := coalesce((select history_cleared_at from pay_methods where user_id = auth.uid()), '-infinity');
  exp_cleared timestamptz := coalesce((select expenses_cleared_at from pay_methods where user_id = auth.uid()), '-infinity');
begin
  perform pay_require();
  select coalesce(jsonb_agg(jsonb_build_object('from_id', t.from_id, 'to_id', t.to_id, 'amount_cents', t.amount_cents, 'parts', t.parts,
           'pending_cents', coalesce((select sum(s.amount_cents) from pay_settlements s
                                      where s.status = 'pending' and s.from_id = t.from_id and s.to_id = t.to_id), 0))
           order by t.amount_cents desc, t.from_id, t.to_id), '[]'::jsonb)
    into tr from pay_plan() t;
  -- metodi di pagamento: i propri e quelli di chi si deve pagare (al Leader tutti)
  select array_agg(distinct u) into people from (
    select me as u
    union select (t->>'to_id')::uuid from jsonb_array_elements(tr) t where boss or (t->>'from_id')::uuid = me
  ) x;
  return jsonb_build_object(
    'me', me,
    'boss', boss,
    'balance_cents', coalesce((select net_cents from pay_balances() where user_id = me), 0),
    'transfers', tr,
    'pending', coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at desc) from pay_settlements s
                         where s.status = 'pending' and (boss or me in (s.from_id, s.to_id))), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(to_jsonb(s) order by s.decided_at desc) from (
                           select * from pay_settlements s where s.status in ('confirmed', 'rejected') and (boss or me in (s.from_id, s.to_id))
                             and s.decided_at > cleared
                           order by s.decided_at desc limit 30) s), '[]'::jsonb),
    'expenses', coalesce((select jsonb_agg(x order by (x->>'created_at') desc) from (
                           select jsonb_build_object('id', e.id, 'title', e.title, 'amount_cents', e.amount_cents, 'payer_id', e.payer_id,
                                    'match_id', e.match_id, 'created_by', e.created_by, 'created_at', e.created_at,
                                    'shares', (select jsonb_agg(jsonb_build_object('user_id', s.user_id, 'amount_cents', s.amount_cents) order by s.user_id)
                                               from pay_shares s where s.expense_id = e.id)) x
                           from pay_expenses e
                           where e.deleted_at is null and e.created_at > exp_cleared and (boss or e.payer_id = me or exists (select 1 from pay_shares s where s.expense_id = e.id and s.user_id = me))
                           order by e.created_at desc limit 60) y), '[]'::jsonb),
    'methods', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'paypal', m.paypal, 'iban', case when m.user_id = me then m.iban else pay_iban_mask(m.iban) end, 'holder', m.holder))
                         from pay_methods m where m.user_id = any (people)), '[]'::jsonb),
    'history_cleared_at', nullif(cleared, '-infinity'),
    'expenses_cleared_at', nullif(exp_cleared, '-infinity'),
    'settings', case when boss then (select jsonb_build_object('public', public, 'preview_users', preview_users) from pay_settings where id = 1) end
  );
end $$;
revoke execute on function public.pay_overview() from public, anon;
grant execute on function public.pay_overview() to authenticated;

-- 5) il taglio scelto dal proprietario: tutto, fino a ora
select public.pay_reset_before(now());
