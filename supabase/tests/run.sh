#!/usr/bin/env bash
# Esegue le migrazioni e gli scenari di test su un Postgres locale.
# Uso: PGHOST=localhost PGPORT=5432 bash supabase/tests/run.sh
set -euo pipefail
cd "$(dirname "$0")"
PSQL="psql -U ${PGUSER:-postgres} -v ON_ERROR_STOP=1 -q"
$PSQL -d postgres -c "drop database if exists calcetto_test" -c "create database calcetto_test" >/dev/null
$PSQL -d calcetto_test -f stubs.sql >/dev/null
for f in ../migrations/*.sql; do
  sed -E 's/^create extension if not exists (pg_net|pg_cron);//' "$f" | $PSQL -d calcetto_test >/dev/null
done
for t in 01_slots.sql 02_partita_completa.sql 03_password.sql 04_leader_book_notify.sql 05_avatars.sql 06_reset_booking.sql 07_venue.sql 08_punishments.sql 09_match_config.sql 10_open_from_start.sql 11_stats_reset.sql 12_guests.sql 13_booking_modes.sql 14_leader_points_team_stats.sql 15_withdrawals.sql 16_grants_members.sql 17_votes_final.sql 18_notification_prefs.sql 19_scorers_logo_mvp.sql 20_delete_former.sql 21_achievements.sql 22_fixes_monnezza_salva.sql 23_nickname_missions.sql 24_secret_votes_late_exact.sql 25_withdraw_after_close_info.sql 26_fantaleader.sql 27_fantaleader_preview.sql 28_fantaleader_rules_v2.sql 29_player_ratings.sql 30_security.sql 31_leader_reserve.sql 32_bundles.sql 33_form_not_played.sql 34_chat_last.sql 35_form_streak.sql 36_votes_grants.sql 37_scorers_noon.sql 38_default_free.sql 39_fl_bundle.sql 40_payments.sql 41_payments_bobbo.sql 42_payments_clear_history.sql 43_payments_other_payer.sql 44_payments_clear_expenses.sql 45_payments_ask_methods.sql 46_payments_iban_masked.sql 47_leader_news.sql 48_payments_cards.sql 49_payments_public.sql 50_payments_qa.sql 51_temp_password_expiry.sql 53_leader_points_kind.sql 54_fanta_solo_bobbo.sql 55_indici.sql 56_payments_plan.sql 57_payments_plan_more.sql 58_payments_reset.sql 59_payments_no_double.sql; do
  echo "== $t"
  # gli scenari scritti prima della migrazione 52 partono dalla modalità «in ordine di arrivo»
  if [ "$t" != "38_default_free.sql" ]; then
    $PSQL -d calcetto_test -c "update app_settings set booking_mode = 'order' where id = 1" -c "update matches set booking_mode = 'order'" >/dev/null
  fi
  $PSQL -d calcetto_test -f "$t" -v ON_ERROR_STOP=0 2>&1 | grep -vE "^ *as_user|^-+(\+-+)*$|^$|NOTICE|wal_level|HINT|^ *\| *\{" || true
  $PSQL -d postgres -c "drop database calcetto_test" -c "create database calcetto_test" >/dev/null
  $PSQL -d calcetto_test -f stubs.sql >/dev/null
  for f in ../migrations/*.sql; do sed -E 's/^create extension if not exists (pg_net|pg_cron);//' "$f" | $PSQL -d calcetto_test >/dev/null; done
done
echo "Migrazioni e scenari eseguiti."
