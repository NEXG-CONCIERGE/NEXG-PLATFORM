#!/usr/bin/env bash
#
# The review rider's login on production, for Apple's and Google's reviewers
# (see scripts/review-rider.sql).
#
# Run it after migration 20270348000100 is on the live database.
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

The NexG Rider app now signs in with:

  review.rider@nexgapp.com   (the password you just typed)

Give it to Apple and Google in the review notes, beside the customer review
account. Once signed in, tap Go online: within 15 seconds a demo delivery at
a review shop is offered. Accept it, then: at the shop, picked up, arriving,
delivered (take any photo as proof). A new one is offered 30 seconds after
each delivery, decline or timeout. Go offline to stop them.
MSG
