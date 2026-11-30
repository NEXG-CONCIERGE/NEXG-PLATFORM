#!/usr/bin/env bash
#
# The review rider's login on production, for Apple's and Google's reviewers
# (see scripts/review-rider.sql).
#
# Run it after migrations 20270364000100 and 20270364000200 are on the live
# database. --remove takes the three logins away; the hidden demo shop and its
# demo orders stay, as order history.
#
#   bash scripts/review-rider.sh           # make it, or set a new password
#   bash scripts/review-rider.sh --remove  # take it away again
#
# It asks for the password rather than taking one on the command line, so it
# never reaches your shell history. Nothing here writes it to disk.

set -euo pipefail

cd "$(dirname "$0")/.."

if [ "${1:-}" = "--remove" ]; then
  echo "Removing the review rider…"
  bash scripts/query-production.sh <<'SQL'
\set ON_ERROR_STOP on
begin;
delete from rider_message   where id::text like 'a7a7a7a7-4444-%';
delete from document        where owner_type = 'rider' and owner_id::text like 'a7a7a7a7-3333-%';
delete from rider           where id::text like 'a7a7a7a7-3333-%';
delete from auth.identities where user_id::text like 'a7a7a7a7-0000-%';
delete from auth.users      where id::text like 'a7a7a7a7-0000-%';
commit;
SQL
  echo "Gone. No more demo deliveries are offered."
  exit 0
fi

printf 'Password for the review rider: '
read -r -s PW
printf '\n'
printf 'Again, to be sure: '
read -r -s PW2
printf '\n'

if [ "$PW" != "$PW2" ]; then
  echo "Those did not match. Nothing was changed." >&2
  exit 1
fi
if [ "${#PW}" -lt 8 ]; then
  echo "Use at least 8 characters. Nothing was changed." >&2
  exit 1
fi

# A psql variable, so a quote in the password cannot change the SQL.
bash scripts/query-production.sh -v pw="$PW" < scripts/review-rider.sql

cat <<'MSG'

The NexG Rider app now signs in with (the password you just typed):

  review.rider@nexg.test       go online for demo deliveries near you
  review.applicant@nexg.test   the sign-up screens, part-way through
  delete.rider@nexg.test       Settings > Delete account (run this again after
                               a reviewer deletes it, to bring it back)

Put all three in the review notes (docs/review-merchants/RIDER_REVIEWER_GUIDE.md
says how). Pay in the demos needs the Nairobi rate card (20270365000200), as real pay does.
MSG
