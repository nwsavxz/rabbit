-- Rabbit Hole scroll leaderboard.
-- Run this once in your Supabase project: Dashboard -> SQL Editor -> New query -> paste -> Run.
--
-- The page never touches the table directly. It only calls the three functions below,
-- so nobody can read other players' secret tokens or set a score to whatever they like.

create table if not exists public.scroll_scores (
  username   text primary key
             check (char_length(username) between 2 and 20 and username ~ '^[A-Za-z0-9_ .-]+$'),
  token      uuid not null,                       -- secret kept in the player's browser
  score      integer not null default 0 check (score >= 0),
  updated_at timestamptz not null default now()
);

-- "Alice" and "alice" are the same player
create unique index if not exists scroll_scores_name_ci on public.scroll_scores (lower(username));

-- Lock the table: no policies means the public key can't read or write it directly.
alter table public.scroll_scores enable row level security;
revoke all on table public.scroll_scores from anon, authenticated;


-- Claim a name for this browser's token. Returns true if the name is now yours
-- (new, or already yours), false if someone else has it.
create or replace function public.claim_name(p_name text, p_token uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  owner uuid;
begin
  p_name := btrim(p_name);
  select token into owner from scroll_scores where lower(username) = lower(p_name);
  if found then
    return owner = p_token;
  end if;
  insert into scroll_scores (username, token) values (p_name, p_token);
  return true;
exception
  when unique_violation then return false;   -- someone claimed it at the same moment
end;
$$;


-- Add scrolls to your own score. Returns your new total.
create or replace function public.add_scroll(p_name text, p_token uuid, p_amount integer)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  new_score integer;
begin
  if p_amount is null or p_amount < 1 or p_amount > 100 then
    raise exception 'amount must be between 1 and 100';
  end if;
  update scroll_scores
     set score = score + p_amount, updated_at = now()
   where lower(username) = lower(btrim(p_name)) and token = p_token
  returning score into new_score;
  if not found then
    raise exception 'name not claimed by this token';
  end if;
  return new_score;
end;
$$;


-- Everyone's name and score, highest first.
create or replace function public.get_leaderboard(p_limit integer default 100)
returns table (username text, score integer)
language sql
stable
security definer
set search_path = public
as $$
  select s.username, s.score
    from scroll_scores s
   order by s.score desc, s.updated_at asc
   limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;


revoke all on function public.claim_name(text, uuid) from public;
revoke all on function public.add_scroll(text, uuid, integer) from public;
revoke all on function public.get_leaderboard(integer) from public;
grant execute on function public.claim_name(text, uuid) to anon, authenticated;
grant execute on function public.add_scroll(text, uuid, integer) to anon, authenticated;
grant execute on function public.get_leaderboard(integer) to anon, authenticated;
