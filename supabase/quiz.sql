-- Rabbit Hole quiz: pay 10 scrolls to play, win 10 per right answer, plus a bonus 5 for 3 out of 3.
-- Run this in Supabase (SQL Editor -> New query -> paste -> Run), after leaderboard.sql.
-- It is safe to run again after changes: it only replaces the functions and keeps all data.
--
-- Each paid quiz gets a row here, and the prize can only be paid once per row,
-- so a quiz can't be claimed twice or without paying first.

create table if not exists public.quiz_plays (
  id          uuid primary key default gen_random_uuid(),
  username    text not null references public.scroll_scores (username) on update cascade on delete cascade,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  correct     smallint check (correct between 0 and 3)
);

alter table public.quiz_plays enable row level security;
revoke all on table public.quiz_plays from anon, authenticated;


-- Take the 10-scroll fee and open a quiz. Returns {"quiz_id": ..., "score": new total}.
create or replace function public.start_quiz(p_name text, p_token uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user  text;
  v_score integer;
  v_id    uuid;
begin
  select username, score into v_user, v_score
    from scroll_scores
   where lower(username) = lower(btrim(p_name)) and token = p_token
     for update;
  if not found then
    raise exception 'name not claimed by this token';
  end if;
  if v_score < 10 then
    raise exception 'not enough scrolls';
  end if;

  update scroll_scores set score = score - 10, updated_at = now()
   where username = v_user
  returning score into v_score;

  insert into quiz_plays (username) values (v_user) returning id into v_id;
  return json_build_object('quiz_id', v_id, 'score', v_score);
end;
$$;


-- Close a quiz and pay 10 scrolls per right answer, plus 5 more if all 3 were right. Returns the new total.
-- A quiz has to be finished within 30 minutes of starting, and only once.
create or replace function public.finish_quiz(p_name text, p_token uuid, p_quiz uuid, p_correct integer)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user  text;
  v_score integer;
begin
  if p_correct is null or p_correct < 0 or p_correct > 3 then
    raise exception 'correct must be between 0 and 3';
  end if;

  select username into v_user
    from scroll_scores
   where lower(username) = lower(btrim(p_name)) and token = p_token
     for update;
  if not found then
    raise exception 'name not claimed by this token';
  end if;

  update quiz_plays set finished_at = now(), correct = p_correct
   where id = p_quiz and username = v_user and finished_at is null
     and started_at > now() - interval '30 minutes';
  if not found then
    raise exception 'quiz not found or already finished';
  end if;

  if p_correct > 0 then
    update scroll_scores
       set score = score + p_correct * 10 + case when p_correct = 3 then 5 else 0 end,
           updated_at = now()
     where username = v_user;
  end if;

  select score into v_score from scroll_scores where username = v_user;
  return v_score;
end;
$$;


revoke all on function public.start_quiz(text, uuid) from public;
revoke all on function public.finish_quiz(text, uuid, uuid, integer) from public;
grant execute on function public.start_quiz(text, uuid) to anon, authenticated;
grant execute on function public.finish_quiz(text, uuid, uuid, integer) to anon, authenticated;
