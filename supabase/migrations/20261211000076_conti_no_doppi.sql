-- Conti: niente pagamenti doppi (11/12/2026). Bobbo aveva segnato «Ho pagato» e, prima di confermarlo, Riccardo
-- ha segnato anche «Ricevuti» da Bobbo: due pagamenti per gli stessi 3 €.
-- 1) Chi riceve (o il Leader per altri) che segna un pagamento mentre c'è già un «Ho pagato» in attesa della stessa
--    persona verso lo stesso destinatario: si conferma quello in attesa, non se ne crea un altro. Se l'importo scritto
--    è più alto, la differenza si aggiunge come pagamento confermato; se è uguale o più basso vale quello in attesa.
-- 2) Confermare un pagamento già confermato non dà errore (il secondo tocco su «Ricevuto» arriva dopo).

create or replace function public.pay_mark_paid(p_to uuid, p_amount_cents int, p_method text, p_from uuid default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); src uuid := coalesce(p_from, auth.uid()); boss boolean := has_leader_powers(auth.uid()); sid bigint;
  pend pay_settlements;
begin
  -- niente assert_not_punished: anche chi è in punizione può saldare i conti (migrazione 64)
  perform pay_require();
  -- si segnano i propri pagamenti, quelli ricevuti (chi riceve conferma da sé) e, per il Leader, quelli di tutti
  if src is distinct from me and p_to is distinct from me and not boss then raise exception 'Puoi segnare solo i tuoi pagamenti'; end if;
  if src = p_to then raise exception 'Chi paga e chi riceve devono essere diversi'; end if;
  if coalesce(p_amount_cents, 0) <= 0 then raise exception 'Scrivi un importo maggiore di zero'; end if;
  if p_method not in ('paypal', 'iban', 'cash') then raise exception 'Metodo di pagamento non valido'; end if;
  if not exists (select 1 from profiles where id = p_to and active) then raise exception 'Chi riceve non è nel gruppo'; end if;
  -- due tocchi rapidi arrivano insieme: il secondo aspetta il primo e poi trova il pagamento già segnato
  perform pg_advisory_xact_lock(hashtextextended('pay_mark:' || src::text || ':' || p_to::text, 0));
  if src = me and exists (select 1 from pay_settlements where from_id = me and to_id = p_to and status = 'pending') then
    raise exception 'Hai già segnato un pagamento a questa persona: aspetta che lo confermi';
  end if;
  -- il Leader che segna per altri (o chi riceve che lo segna da sé) conferma subito
  if (src <> me and boss) or p_to = me then
    -- c'è già un «Ho pagato» in attesa: si conferma quello (migrazione 76)
    select * into pend from pay_settlements where from_id = src and to_id = p_to and status = 'pending'
    order by created_at limit 1 for update;
    if pend.id is not null then
      update pay_settlements set status = 'confirmed', decided_by = me, decided_at = now() where id = pend.id;
      sid := pend.id;
      if p_amount_cents > pend.amount_cents then
        insert into pay_settlements (from_id, to_id, amount_cents, method, status, created_by, decided_by, decided_at)
        values (src, p_to, p_amount_cents - pend.amount_cents, p_method, 'confirmed', me, me, now());
      end if;
      perform notify(array(select x from unnest(array[src, p_to]) x where x <> me and pay_can_see(x)), 'pay_confirmed', 'Pagamento confermato',
        display_name(me) || ' ha confermato che ' || display_name(src) || ' ha dato ' || pay_eur(greatest(p_amount_cents, pend.amount_cents)) || ' a ' || display_name(p_to) || '.', '/pagamenti');
    else
      insert into pay_settlements (from_id, to_id, amount_cents, method, status, created_by, decided_by, decided_at)
      values (src, p_to, p_amount_cents, p_method, 'confirmed', me, me, now()) returning id into sid;
      perform notify(array(select x from unnest(array[src, p_to]) x where x <> me and pay_can_see(x)), 'pay_confirmed', 'Pagamento registrato',
        display_name(me) || ' ha segnato che ' || display_name(src) || ' ha dato ' || pay_eur(p_amount_cents) || ' a ' || display_name(p_to) || '.', '/pagamenti');
    end if;
    perform pay_cards_settle(array[src]);
  else
    insert into pay_settlements (from_id, to_id, amount_cents, method, created_by)
    values (src, p_to, p_amount_cents, p_method, me) returning id into sid;
    perform notify(array(select x from unnest(array[p_to]) x where pay_can_see(x)), 'pay_check', 'Ti hanno pagato?',
      display_name(src) || ' dice di averti dato ' || pay_eur(p_amount_cents) || ' con ' ||
      case p_method when 'paypal' then 'PayPal' when 'iban' then 'bonifico' else 'contanti' end || ': conferma se li hai ricevuti.', '/pagamenti');
  end if;
  return sid;
end $$;
revoke execute on function public.pay_mark_paid(uuid, int, text, uuid) from public, anon;
grant execute on function public.pay_mark_paid(uuid, int, text, uuid) to authenticated;

create or replace function public.pay_decide(p_id bigint, p_ok boolean) returns void
language plpgsql security definer set search_path = public as $$
declare s pay_settlements; me uuid := auth.uid();
begin
  -- niente assert_not_punished: anche chi è in punizione può saldare i conti (migrazione 64)
  perform pay_require();
  select * into s from pay_settlements where id = p_id and status = 'pending' for update;
  if s.id is null then
    -- già confermato (per esempio da «Ricevuti» un attimo prima): va bene così (migrazione 76)
    if p_ok and exists (select 1 from pay_settlements where id = p_id and status = 'confirmed' and (to_id = me or has_leader_powers(me))) then return; end if;
    raise exception 'Pagamento non trovato o già deciso';
  end if;
  if me is distinct from s.to_id and not has_leader_powers(me) then raise exception 'Può confermarlo solo chi riceve i soldi'; end if;
  update pay_settlements set status = case when p_ok then 'confirmed' else 'rejected' end, decided_by = me, decided_at = now() where id = p_id;
  perform notify(array(select x from unnest(array[s.from_id]) x where x <> me and pay_can_see(x)),
    case when p_ok then 'pay_confirmed' else 'pay_rejected' end,
    case when p_ok then 'Pagamento confermato' else 'Pagamento non ricevuto' end,
    case when p_ok then display_name(s.to_id) || ' ha confermato di aver ricevuto ' || pay_eur(s.amount_cents) || '.'
         else display_name(s.to_id) || ' dice di non aver ricevuto ' || pay_eur(s.amount_cents) || ': il debito resta aperto.' end,
    '/pagamenti');
  if p_ok then perform pay_cards_settle(array[s.from_id]); end if;
end $$;
revoke execute on function public.pay_decide(bigint, boolean) from public, anon;
grant execute on function public.pay_decide(bigint, boolean) to authenticated;
