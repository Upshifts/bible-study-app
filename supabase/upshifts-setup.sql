-- ============================================================================
-- MANNA: Bible engagement and rewards for Upshifts Bible  (Supabase / Postgres)
-- Run this whole file once in Supabase: SQL Editor -> New query -> paste -> Run.
-- Safe to run again: it only creates what is missing and replaces the functions.
--
-- Security model
--   * Every table has Row Level Security. Signed-in users can READ their own rows.
--   * Nobody can INSERT, UPDATE or DELETE from the app. All changes go through the
--     functions below (SECURITY DEFINER), which check everything on the server,
--     use the server's clock, and write the ledger and the balance together.
--   * Every award has a unique (user, kind, ref) key, so the same award can never
--     be given twice. Every client call carries a unique transaction id, so a
--     replayed request does nothing.
-- ============================================================================

create extension if not exists pgcrypto;

-- ---------- tables ----------
create table if not exists public.manna_chapters (
  book text not null, chapter int not null, verses int not null check (verses > 0),
  primary key (book, chapter)
);

create table if not exists public.manna_profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  balance int not null default 0 check (balance >= 0),
  lifetime int not null default 0 check (lifetime >= 0),
  streak int not null default 0, best_streak int not null default 0,
  last_goal_day date,
  grace_days int not null default 0 check (grace_days between 0 and 3),
  chapters_total int not null default 0, seconds_total bigint not null default 0,
  tz text not null default 'UTC', tz_changed_at timestamptz,
  last_beat timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.manna_ledger (
  id bigint generated always as identity primary key,
  tx uuid not null unique default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('login','minutes10','verse','chapter','twochapters','streak7','streak30','redeem','grace_used')),
  amount int not null,
  ref text not null,
  day date not null,
  created_at timestamptz not null default now(),
  unique (user_id, kind, ref)
);
create index if not exists manna_ledger_user_time on public.manna_ledger (user_id, created_at desc);

create table if not exists public.manna_days (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  active_seconds int not null default 0 check (active_seconds >= 0),
  verses int not null default 0, verse_awards int not null default 0,
  chapters int not null default 0, chapter_awards int not null default 0,
  goal_met boolean not null default false,
  primary key (user_id, day)
);

create table if not exists public.manna_reading (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null, book text not null, chapter int not null,
  seconds int not null default 0, seen int[] not null default '{}', done boolean not null default false,
  primary key (user_id, day, book, chapter),
  foreign key (book, chapter) references public.manna_chapters (book, chapter)
);

create table if not exists public.manna_beats (
  user_id uuid not null references auth.users (id) on delete cascade,
  tx uuid not null, at timestamptz not null default now(),
  primary key (user_id, tx)
);

create table if not exists public.manna_items (
  id text primary key,
  kind text not null check (kind in ('theme','voice','plan','badge','grace')),
  name text not null, note text not null default '',
  cost int not null check (cost > 0),
  active boolean not null default true,
  sort int not null default 0
);

create table if not exists public.manna_unlocks (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_id text not null references public.manna_items (id),
  created_at timestamptz not null default now(),
  primary key (user_id, item_id)
);

-- ---------- the store ----------
insert into public.manna_items (id, kind, name, note, cost, sort) values
  ('theme:rose','theme','Rose Night','A deep rose night theme',500,10),
  ('theme:peach','theme','Peach Night','A warm peach night theme',500,11),
  ('theme:lavender','theme','Lavender Night','A soft lavender night theme',500,12),
  ('theme:violet','theme','Violet','A rich violet theme',500,13),
  ('theme:walnut','theme','Walnut','A warm walnut theme',500,14),
  ('theme:rosewood','theme','Dusty Rose','A dusty rose theme',500,15),
  ('theme:manna','theme','Manna','Light purple, turquoise and white',500,1),
  ('theme:jordan','theme','Jordan','Clear turquoise waters',500,2),
  ('theme:royal','theme','Royal','Royal purple and gold, for evening reading',500,3),
  ('theme:pearl','theme','Pearl','Pearl white with a turquoise edge',500,4),
  ('voice:darren-genesis','voice','Genesis read by Darren L. Slider','A second narrator for Genesis, the same voice as Exodus and Leviticus',1000,20),
  ('plan:names-of-god','plan','The Names of God','21 days with the names God gives Himself',1500,30),
  ('plan:prayers-of-the-bible','plan','Prayers of the Bible','30 days praying with the great prayers of Scripture',1500,31),
  ('plan:promises','plan','Promises to Stand On','14 days in the promises of God',1500,32),
  ('badge:faithful','badge','Faithful Reader','A badge for your journey page',3000,40),
  ('badge:psalmist','badge','Psalmist','A badge for your journey page',3000,41),
  ('badge:berean','badge','Berean','They searched the Scriptures daily (Acts 17:11)',3000,42),
  ('badge:lamp','badge','Lamp to My Feet','Thy word is a lamp unto my feet (Psalm 119:105)',3000,43),
  ('grace','grace','Grace Day','Protects your streak for one missed day. Keep up to 3.',200,50)
on conflict (id) do update set kind = excluded.kind, name = excluded.name, note = excluded.note, cost = excluded.cost, sort = excluded.sort;

-- ---------- Row Level Security: read your own rows, write nothing ----------
alter table public.manna_chapters enable row level security;
alter table public.manna_profiles enable row level security;
alter table public.manna_ledger enable row level security;
alter table public.manna_days enable row level security;
alter table public.manna_reading enable row level security;
alter table public.manna_beats enable row level security;
alter table public.manna_items enable row level security;
alter table public.manna_unlocks enable row level security;

drop policy if exists "read chapters" on public.manna_chapters;
create policy "read chapters" on public.manna_chapters for select to authenticated using (true);
drop policy if exists "read items" on public.manna_items;
create policy "read items" on public.manna_items for select to anon, authenticated using (active);
drop policy if exists "own profile" on public.manna_profiles;
create policy "own profile" on public.manna_profiles for select to authenticated using (user_id = auth.uid());
drop policy if exists "own ledger" on public.manna_ledger;
create policy "own ledger" on public.manna_ledger for select to authenticated using (user_id = auth.uid());
drop policy if exists "own days" on public.manna_days;
create policy "own days" on public.manna_days for select to authenticated using (user_id = auth.uid());
drop policy if exists "own reading" on public.manna_reading;
create policy "own reading" on public.manna_reading for select to authenticated using (user_id = auth.uid());
drop policy if exists "own unlocks" on public.manna_unlocks;
create policy "own unlocks" on public.manna_unlocks for select to authenticated using (user_id = auth.uid());

grant select on public.manna_chapters, public.manna_profiles, public.manna_ledger, public.manna_days, public.manna_reading, public.manna_items, public.manna_unlocks to authenticated;
grant select on public.manna_items to anon;
revoke insert, update, delete, truncate on public.manna_chapters, public.manna_profiles, public.manna_ledger, public.manna_days,
  public.manna_reading, public.manna_beats, public.manna_items, public.manna_unlocks from anon, authenticated;

-- ---------- helpers (not callable from the app) ----------
create or replace function public._manna_uid() returns uuid language plpgsql stable as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in' using errcode = '28000'; end if;
  return u;
end $$;

create or replace function public._manna_today(p_tz text) returns date language sql stable as $$
  select (now() at time zone coalesce(p_tz, 'UTC'))::date
$$;

-- give an award once; returns the amount given (0 if it was already given)
create or replace function public._manna_award(p_uid uuid, p_kind text, p_amount int, p_ref text, p_day date)
returns int language plpgsql as $$
declare n int;
begin
  insert into public.manna_ledger (user_id, kind, amount, ref, day) values (p_uid, p_kind, p_amount, p_ref, p_day)
  on conflict (user_id, kind, ref) do nothing;
  get diagnostics n = row_count;
  if n = 0 then return 0; end if;
  update public.manna_profiles set balance = balance + p_amount, lifetime = lifetime + greatest(p_amount, 0) where user_id = p_uid;
  return p_amount;
end $$;

-- ---------- the state the app shows ----------
create or replace function public.manna_state() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); p public.manna_profiles; d date; r jsonb;
begin
  select * into p from public.manna_profiles where user_id = uid;
  if not found then
    insert into public.manna_profiles (user_id) values (uid) on conflict do nothing;
    select * into p from public.manna_profiles where user_id = uid;
  end if;
  d := public._manna_today(p.tz);
  select jsonb_build_object(
    'balance', p.balance, 'lifetime', p.lifetime,
    'streak', case when p.last_goal_day >= d - 1 or (p.last_goal_day = d - 2 and p.grace_days > 0) then p.streak else 0 end,
    'best_streak', p.best_streak, 'grace_days', p.grace_days,
    'chapters_total', p.chapters_total, 'seconds_total', p.seconds_total, 'tz', p.tz, 'today', d,
    'today_stats', coalesce((select to_jsonb(x) - 'user_id' from public.manna_days x where x.user_id = uid and x.day = d), jsonb_build_object('day', d, 'active_seconds', 0, 'verses', 0, 'chapters', 0, 'goal_met', false)),
    'week', coalesce((select jsonb_agg(jsonb_build_object('day', g::date, 'seconds', coalesce(x.active_seconds, 0), 'chapters', coalesce(x.chapters, 0), 'goal', coalesce(x.goal_met, false)) order by g)
              from generate_series(d - 6, d, interval '1 day') g left join public.manna_days x on x.user_id = uid and x.day = g::date), '[]'::jsonb),
    'unlocks', coalesce((select jsonb_agg(item_id order by created_at) from public.manna_unlocks where user_id = uid), '[]'::jsonb),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'name', name, 'note', note, 'cost', cost) order by sort) from public.manna_items where active), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'amount', amount, 'ref', ref, 'at', created_at) order by created_at desc)
              from (select * from public.manna_ledger where user_id = uid order by created_at desc limit 25) l), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- ---------- opening the app: the daily login award ----------
create or replace function public.manna_hello(p_tz text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); p public.manna_profiles; d date; got int;
begin
  insert into public.manna_profiles (user_id) values (uid) on conflict do nothing;
  select * into p from public.manna_profiles where user_id = uid for update;
  -- the phone's time zone sets when the day turns over; it may change at most once a day (travel), so days cannot be gamed
  if p_tz is not null and p_tz <> p.tz and exists (select 1 from pg_timezone_names where name = p_tz)
     and (p.tz_changed_at is null or p.tz_changed_at < now() - interval '20 hours') then
    update public.manna_profiles set tz = p_tz, tz_changed_at = now() where user_id = uid;
    p.tz := p_tz;
  end if;
  d := public._manna_today(p.tz);
  got := public._manna_award(uid, 'login', 10, 'login:' || d, d);
  return public.manna_state() || jsonb_build_object('awarded', case when got > 0 then jsonb_build_array(jsonb_build_object('kind', 'login', 'amount', got)) else '[]'::jsonb end);
end $$;

-- ---------- reading: a heartbeat every ~30 seconds while the reader is really being read ----------
-- p_tx: unique id of this beat (a replay does nothing); p_book/p_chapter: the chapter on screen;
-- p_seen: verse numbers that were on screen long enough to be read since the last beat.
create or replace function public.manna_beat(p_tx uuid, p_book text, p_chapter int, p_seen int[] default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := public._manna_uid(); p public.manna_profiles; d date; nv int; delta int := 0;
  rd public.manna_reading; dy public.manna_days; allowed int; add_v int[]; v int; got int; aw jsonb := '[]'::jsonb;
  was_goal boolean; n int;
begin
  if p_tx is null then raise exception 'missing transaction id'; end if;
  insert into public.manna_beats (user_id, tx) values (uid, p_tx) on conflict do nothing;
  get diagnostics n = row_count;
  if n = 0 then return jsonb_build_object('duplicate', true); end if;

  select verses into nv from public.manna_chapters where book = p_book and chapter = p_chapter;
  if nv is null then raise exception 'unknown chapter %', p_book || ' ' || p_chapter; end if;

  insert into public.manna_profiles (user_id) values (uid) on conflict do nothing;
  select * into p from public.manna_profiles where user_id = uid for update;   -- one beat at a time per reader
  d := public._manna_today(p.tz);

  -- active time comes from the server clock: the gap since the last beat, only if beats are close together, at most 35 s
  if p.last_beat is not null and now() - p.last_beat <= interval '75 seconds' then
    delta := least(35, greatest(0, floor(extract(epoch from now() - p.last_beat))::int));
  end if;
  update public.manna_profiles set last_beat = now(), seconds_total = seconds_total + delta where user_id = uid;

  insert into public.manna_days (user_id, day) values (uid, d) on conflict do nothing;
  select * into dy from public.manna_days where user_id = uid and day = d for update;
  was_goal := dy.goal_met;
  update public.manna_days set active_seconds = active_seconds + delta where user_id = uid and day = d returning * into dy;

  insert into public.manna_reading (user_id, day, book, chapter) values (uid, d, p_book, p_chapter) on conflict do nothing;
  update public.manna_reading set seconds = seconds + delta where user_id = uid and day = d and book = p_book and chapter = p_chapter returning * into rd;

  -- verses count as read only at a believable pace: at least 2 seconds a verse on this chapter today
  allowed := least(nv, floor(rd.seconds / 2.0)::int) - coalesce(cardinality(rd.seen), 0);
  if allowed > 0 then
    select coalesce(array_agg(x order by x), '{}') into add_v
      from (select distinct x from unnest(coalesce(p_seen, '{}')) x where x between 1 and nv and not (x = any (rd.seen)) order by x limit allowed) s;
    if cardinality(add_v) > 0 then
      update public.manna_reading set seen = (select array_agg(distinct y order by y) from unnest(seen || add_v) y)
        where user_id = uid and day = d and book = p_book and chapter = p_chapter returning * into rd;
      update public.manna_days set verses = verses + cardinality(add_v) where user_id = uid and day = d returning * into dy;
      -- +5 a verse, for up to 30 verses a day
      foreach v in array add_v loop
        exit when dy.verse_awards >= 30;
        got := public._manna_award(uid, 'verse', 5, 'v:' || d || ':' || p_book || ':' || p_chapter || ':' || v, d);
        if got > 0 then
          update public.manna_days set verse_awards = verse_awards + 1 where user_id = uid and day = d returning * into dy;
          aw := aw || jsonb_build_object('kind', 'verse', 'amount', got);
        end if;
      end loop;
    end if;
  end if;

  -- 10 active minutes: +30 once a day
  if dy.active_seconds >= 600 then
    got := public._manna_award(uid, 'minutes10', 30, 'm10:' || d, d);
    if got > 0 then aw := aw || jsonb_build_object('kind', 'minutes10', 'amount', got); end if;
  end if;

  -- a chapter is complete when every verse was read and enough time was spent on it: +50 (up to 12 chapters a day)
  if not rd.done and cardinality(rd.seen) >= nv and rd.seconds >= greatest(45, nv * 2) then
    update public.manna_reading set done = true where user_id = uid and day = d and book = p_book and chapter = p_chapter;
    update public.manna_days set chapters = chapters + 1 where user_id = uid and day = d returning * into dy;
    update public.manna_profiles set chapters_total = chapters_total + 1 where user_id = uid;
    if dy.chapter_awards < 12 then
      got := public._manna_award(uid, 'chapter', 50, 'ch:' || d || ':' || p_book || ':' || p_chapter, d);
      if got > 0 then
        update public.manna_days set chapter_awards = chapter_awards + 1 where user_id = uid and day = d returning * into dy;
        aw := aw || jsonb_build_object('kind', 'chapter', 'amount', got, 'ref', p_book || ' ' || p_chapter);
      end if;
    end if;
    if dy.chapters >= 2 then
      got := public._manna_award(uid, 'twochapters', 100, 'two:' || d, d);
      if got > 0 then aw := aw || jsonb_build_object('kind', 'twochapters', 'amount', got); end if;
    end if;
  end if;

  -- the daily reading goal: 10 active minutes or one whole chapter. It moves the streak once a day.
  if not was_goal and (dy.active_seconds >= 600 or dy.chapters >= 1) then
    update public.manna_days set goal_met = true where user_id = uid and day = d;
    select * into p from public.manna_profiles where user_id = uid;
    if p.last_goal_day = d - 1 then
      p.streak := p.streak + 1;
    elsif p.last_goal_day = d - 2 and p.grace_days > 0 then
      -- a Grace Day covers yesterday
      perform public._manna_award(uid, 'grace_used', 0, 'grace:' || (d - 1), d);
      update public.manna_profiles set grace_days = grace_days - 1 where user_id = uid;
      p.streak := p.streak + 1;
      aw := aw || jsonb_build_object('kind', 'grace_used', 'amount', 0);
    elsif p.last_goal_day is distinct from d then
      p.streak := 1;
    end if;
    update public.manna_profiles set streak = p.streak, best_streak = greatest(best_streak, p.streak), last_goal_day = d where user_id = uid;
    if p.streak > 0 and p.streak % 7 = 0 then
      got := public._manna_award(uid, 'streak7', 200, 'st7:' || d, d);
      if got > 0 then aw := aw || jsonb_build_object('kind', 'streak7', 'amount', got, 'streak', p.streak); end if;
    end if;
    if p.streak > 0 and p.streak % 30 = 0 then
      got := public._manna_award(uid, 'streak30', 1000, 'st30:' || d, d);
      if got > 0 then aw := aw || jsonb_build_object('kind', 'streak30', 'amount', got, 'streak', p.streak); end if;
    end if;
    aw := aw || jsonb_build_object('kind', 'goal', 'amount', 0, 'streak', p.streak);
  end if;

  delete from public.manna_beats where user_id = uid and at < now() - interval '3 days';
  select balance into n from public.manna_profiles where user_id = uid;
  return jsonb_build_object('awarded', aw, 'balance', n, 'credited', delta,
    'today', jsonb_build_object('active_seconds', dy.active_seconds, 'verses', dy.verses, 'chapters', dy.chapters),
    'chapter', jsonb_build_object('seen', cardinality(rd.seen), 'verses', nv, 'seconds', rd.seconds, 'done', rd.done or (cardinality(rd.seen) >= nv and rd.seconds >= greatest(45, nv * 2))));
end $$;

-- ---------- the store: redeem atomically ----------
create or replace function public.manna_redeem(p_tx uuid, p_item text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); p public.manna_profiles; it public.manna_items; d date;
begin
  if p_tx is null then raise exception 'missing transaction id'; end if;
  if exists (select 1 from public.manna_ledger where tx = p_tx) then
    return public.manna_state() || jsonb_build_object('ok', true, 'duplicate', true);
  end if;
  insert into public.manna_profiles (user_id) values (uid) on conflict do nothing;
  select * into p from public.manna_profiles where user_id = uid for update;
  select * into it from public.manna_items where id = p_item and active;
  if not found then return jsonb_build_object('ok', false, 'error', 'This reward is not available.'); end if;
  if it.kind = 'grace' then
    if p.grace_days >= 3 then return jsonb_build_object('ok', false, 'error', 'You already keep 3 Grace Days, the most you can hold.'); end if;
  elsif exists (select 1 from public.manna_unlocks where user_id = uid and item_id = it.id) then
    return jsonb_build_object('ok', false, 'error', 'You already have this.');
  end if;
  if p.balance < it.cost then return jsonb_build_object('ok', false, 'error', 'Not enough Manna yet.'); end if;
  d := public._manna_today(p.tz);
  insert into public.manna_ledger (tx, user_id, kind, amount, ref, day) values (p_tx, uid, 'redeem', -it.cost, 'redeem:' || p_tx, d);
  update public.manna_profiles set balance = balance - it.cost,
    grace_days = grace_days + case when it.kind = 'grace' then 1 else 0 end where user_id = uid;
  if it.kind <> 'grace' then insert into public.manna_unlocks (user_id, item_id) values (uid, it.id); end if;
  return public.manna_state() || jsonb_build_object('ok', true, 'item', it.id);
end $$;

-- only signed-in users may call the four public functions; the helpers are internal
revoke all on function public._manna_uid(), public._manna_today(text), public._manna_award(uuid, text, int, text, date) from public, anon, authenticated;
revoke all on function public.manna_state(), public.manna_hello(text), public.manna_beat(uuid, text, int, int[]), public.manna_redeem(uuid, text) from public, anon;
grant execute on function public.manna_state(), public.manna_hello(text), public.manna_beat(uuid, text, int, int[]), public.manna_redeem(uuid, text) to authenticated;

-- ---------- verse counts for every chapter (used to check that a chapter was read through) ----------
insert into public.manna_chapters(book,chapter,verses) values
('Genesis',1,31),
('Genesis',2,25),
('Genesis',3,24),
('Genesis',4,26),
('Genesis',5,32),
('Genesis',6,22),
('Genesis',7,24),
('Genesis',8,22),
('Genesis',9,29),
('Genesis',10,32),
('Genesis',11,32),
('Genesis',12,20),
('Genesis',13,18),
('Genesis',14,24),
('Genesis',15,21),
('Genesis',16,16),
('Genesis',17,27),
('Genesis',18,33),
('Genesis',19,38),
('Genesis',20,18),
('Genesis',21,34),
('Genesis',22,24),
('Genesis',23,20),
('Genesis',24,67),
('Genesis',25,34),
('Genesis',26,35),
('Genesis',27,46),
('Genesis',28,22),
('Genesis',29,35),
('Genesis',30,43),
('Genesis',31,55),
('Genesis',32,32),
('Genesis',33,20),
('Genesis',34,31),
('Genesis',35,29),
('Genesis',36,43),
('Genesis',37,36),
('Genesis',38,30),
('Genesis',39,23),
('Genesis',40,23),
('Genesis',41,57),
('Genesis',42,38),
('Genesis',43,34),
('Genesis',44,34),
('Genesis',45,28),
('Genesis',46,34),
('Genesis',47,31),
('Genesis',48,22),
('Genesis',49,33),
('Genesis',50,26),
('Exodus',1,22),
('Exodus',2,25),
('Exodus',3,22),
('Exodus',4,31),
('Exodus',5,23),
('Exodus',6,30),
('Exodus',7,25),
('Exodus',8,32),
('Exodus',9,35),
('Exodus',10,29),
('Exodus',11,10),
('Exodus',12,51),
('Exodus',13,22),
('Exodus',14,31),
('Exodus',15,27),
('Exodus',16,36),
('Exodus',17,16),
('Exodus',18,27),
('Exodus',19,25),
('Exodus',20,26),
('Exodus',21,36),
('Exodus',22,31),
('Exodus',23,33),
('Exodus',24,18),
('Exodus',25,40),
('Exodus',26,37),
('Exodus',27,21),
('Exodus',28,43),
('Exodus',29,46),
('Exodus',30,38),
('Exodus',31,18),
('Exodus',32,35),
('Exodus',33,23),
('Exodus',34,35),
('Exodus',35,35),
('Exodus',36,38),
('Exodus',37,29),
('Exodus',38,31),
('Exodus',39,43),
('Exodus',40,38),
('Leviticus',1,17),
('Leviticus',2,16),
('Leviticus',3,17),
('Leviticus',4,35),
('Leviticus',5,19),
('Leviticus',6,30),
('Leviticus',7,38),
('Leviticus',8,36),
('Leviticus',9,24),
('Leviticus',10,20),
('Leviticus',11,47),
('Leviticus',12,8),
('Leviticus',13,59),
('Leviticus',14,57),
('Leviticus',15,33),
('Leviticus',16,34),
('Leviticus',17,16),
('Leviticus',18,30),
('Leviticus',19,37),
('Leviticus',20,27),
('Leviticus',21,24),
('Leviticus',22,33),
('Leviticus',23,44),
('Leviticus',24,23),
('Leviticus',25,55),
('Leviticus',26,46),
('Leviticus',27,34),
('Numbers',1,54),
('Numbers',2,34),
('Numbers',3,51),
('Numbers',4,49),
('Numbers',5,31),
('Numbers',6,27),
('Numbers',7,89),
('Numbers',8,26),
('Numbers',9,23),
('Numbers',10,36),
('Numbers',11,35),
('Numbers',12,16),
('Numbers',13,33),
('Numbers',14,45),
('Numbers',15,41),
('Numbers',16,50),
('Numbers',17,13),
('Numbers',18,32),
('Numbers',19,22),
('Numbers',20,29),
('Numbers',21,35),
('Numbers',22,41),
('Numbers',23,30),
('Numbers',24,25),
('Numbers',25,18),
('Numbers',26,65),
('Numbers',27,23),
('Numbers',28,31),
('Numbers',29,40),
('Numbers',30,16),
('Numbers',31,54),
('Numbers',32,42),
('Numbers',33,56),
('Numbers',34,29),
('Numbers',35,34),
('Numbers',36,13),
('Deuteronomy',1,46),
('Deuteronomy',2,37),
('Deuteronomy',3,29),
('Deuteronomy',4,49),
('Deuteronomy',5,33),
('Deuteronomy',6,25),
('Deuteronomy',7,26),
('Deuteronomy',8,20),
('Deuteronomy',9,29),
('Deuteronomy',10,22),
('Deuteronomy',11,32),
('Deuteronomy',12,32),
('Deuteronomy',13,18),
('Deuteronomy',14,29),
('Deuteronomy',15,23),
('Deuteronomy',16,22),
('Deuteronomy',17,20),
('Deuteronomy',18,22),
('Deuteronomy',19,21),
('Deuteronomy',20,20),
('Deuteronomy',21,23),
('Deuteronomy',22,30),
('Deuteronomy',23,25),
('Deuteronomy',24,22),
('Deuteronomy',25,19),
('Deuteronomy',26,19),
('Deuteronomy',27,26),
('Deuteronomy',28,68),
('Deuteronomy',29,29),
('Deuteronomy',30,20),
('Deuteronomy',31,30),
('Deuteronomy',32,52),
('Deuteronomy',33,29),
('Deuteronomy',34,12),
('Joshua',1,18),
('Joshua',2,24),
('Joshua',3,17),
('Joshua',4,24),
('Joshua',5,15),
('Joshua',6,27),
('Joshua',7,26),
('Joshua',8,35),
('Joshua',9,27),
('Joshua',10,43),
('Joshua',11,23),
('Joshua',12,24),
('Joshua',13,33),
('Joshua',14,15),
('Joshua',15,63),
('Joshua',16,10),
('Joshua',17,18),
('Joshua',18,28),
('Joshua',19,51),
('Joshua',20,9),
('Joshua',21,45),
('Joshua',22,34),
('Joshua',23,16),
('Joshua',24,33),
('Judges',1,36),
('Judges',2,23),
('Judges',3,31),
('Judges',4,24),
('Judges',5,31),
('Judges',6,40),
('Judges',7,25),
('Judges',8,35),
('Judges',9,57),
('Judges',10,18),
('Judges',11,40),
('Judges',12,15),
('Judges',13,25),
('Judges',14,20),
('Judges',15,20),
('Judges',16,31),
('Judges',17,13),
('Judges',18,31),
('Judges',19,30),
('Judges',20,48),
('Judges',21,25),
('Ruth',1,22),
('Ruth',2,23),
('Ruth',3,18),
('Ruth',4,22),
('1 Samuel',1,28),
('1 Samuel',2,36),
('1 Samuel',3,21),
('1 Samuel',4,22),
('1 Samuel',5,12),
('1 Samuel',6,21),
('1 Samuel',7,17),
('1 Samuel',8,22),
('1 Samuel',9,27),
('1 Samuel',10,27),
('1 Samuel',11,15),
('1 Samuel',12,25),
('1 Samuel',13,23),
('1 Samuel',14,52),
('1 Samuel',15,35),
('1 Samuel',16,23),
('1 Samuel',17,58),
('1 Samuel',18,30),
('1 Samuel',19,24),
('1 Samuel',20,42),
('1 Samuel',21,15),
('1 Samuel',22,23),
('1 Samuel',23,29),
('1 Samuel',24,22),
('1 Samuel',25,44),
('1 Samuel',26,25),
('1 Samuel',27,12),
('1 Samuel',28,25),
('1 Samuel',29,11),
('1 Samuel',30,31),
('1 Samuel',31,13),
('2 Samuel',1,27),
('2 Samuel',2,32),
('2 Samuel',3,39),
('2 Samuel',4,12),
('2 Samuel',5,25),
('2 Samuel',6,23),
('2 Samuel',7,29),
('2 Samuel',8,18),
('2 Samuel',9,13),
('2 Samuel',10,19),
('2 Samuel',11,27),
('2 Samuel',12,31),
('2 Samuel',13,39),
('2 Samuel',14,33),
('2 Samuel',15,37),
('2 Samuel',16,23),
('2 Samuel',17,29),
('2 Samuel',18,33),
('2 Samuel',19,43),
('2 Samuel',20,26),
('2 Samuel',21,22),
('2 Samuel',22,51),
('2 Samuel',23,39),
('2 Samuel',24,25),
('1 Kings',1,53),
('1 Kings',2,46),
('1 Kings',3,28),
('1 Kings',4,34),
('1 Kings',5,18),
('1 Kings',6,38),
('1 Kings',7,51),
('1 Kings',8,66),
('1 Kings',9,28),
('1 Kings',10,29),
('1 Kings',11,43),
('1 Kings',12,33),
('1 Kings',13,34),
('1 Kings',14,31),
('1 Kings',15,34),
('1 Kings',16,34),
('1 Kings',17,24),
('1 Kings',18,46),
('1 Kings',19,21),
('1 Kings',20,43),
('1 Kings',21,29),
('1 Kings',22,53),
('2 Kings',1,18),
('2 Kings',2,25),
('2 Kings',3,27),
('2 Kings',4,44),
('2 Kings',5,27),
('2 Kings',6,33),
('2 Kings',7,20),
('2 Kings',8,29),
('2 Kings',9,37),
('2 Kings',10,36),
('2 Kings',11,21),
('2 Kings',12,21),
('2 Kings',13,25),
('2 Kings',14,29),
('2 Kings',15,38),
('2 Kings',16,20),
('2 Kings',17,41),
('2 Kings',18,37),
('2 Kings',19,37),
('2 Kings',20,21),
('2 Kings',21,26),
('2 Kings',22,20),
('2 Kings',23,37),
('2 Kings',24,20),
('2 Kings',25,30),
('1 Chronicles',1,54),
('1 Chronicles',2,55),
('1 Chronicles',3,24),
('1 Chronicles',4,43),
('1 Chronicles',5,26),
('1 Chronicles',6,81),
('1 Chronicles',7,40),
('1 Chronicles',8,40),
('1 Chronicles',9,44),
('1 Chronicles',10,14),
('1 Chronicles',11,47),
('1 Chronicles',12,40),
('1 Chronicles',13,14),
('1 Chronicles',14,17),
('1 Chronicles',15,29),
('1 Chronicles',16,43),
('1 Chronicles',17,27),
('1 Chronicles',18,17),
('1 Chronicles',19,19),
('1 Chronicles',20,8),
('1 Chronicles',21,30),
('1 Chronicles',22,19),
('1 Chronicles',23,32),
('1 Chronicles',24,31),
('1 Chronicles',25,31),
('1 Chronicles',26,32),
('1 Chronicles',27,34),
('1 Chronicles',28,21),
('1 Chronicles',29,30),
('2 Chronicles',1,17),
('2 Chronicles',2,18),
('2 Chronicles',3,17),
('2 Chronicles',4,22),
('2 Chronicles',5,14),
('2 Chronicles',6,42),
('2 Chronicles',7,22),
('2 Chronicles',8,18),
('2 Chronicles',9,31),
('2 Chronicles',10,19),
('2 Chronicles',11,23),
('2 Chronicles',12,16),
('2 Chronicles',13,22),
('2 Chronicles',14,15),
('2 Chronicles',15,19),
('2 Chronicles',16,14),
('2 Chronicles',17,19),
('2 Chronicles',18,34),
('2 Chronicles',19,11),
('2 Chronicles',20,37),
('2 Chronicles',21,20),
('2 Chronicles',22,12),
('2 Chronicles',23,21),
('2 Chronicles',24,27),
('2 Chronicles',25,28),
('2 Chronicles',26,23),
('2 Chronicles',27,9),
('2 Chronicles',28,27),
('2 Chronicles',29,36),
('2 Chronicles',30,27),
('2 Chronicles',31,21),
('2 Chronicles',32,33),
('2 Chronicles',33,25),
('2 Chronicles',34,33),
('2 Chronicles',35,27),
('2 Chronicles',36,23),
('Ezra',1,11),
('Ezra',2,70),
('Ezra',3,13),
('Ezra',4,24),
('Ezra',5,17),
('Ezra',6,22),
('Ezra',7,28),
('Ezra',8,36),
('Ezra',9,15),
('Ezra',10,44),
('Nehemiah',1,11),
('Nehemiah',2,20),
('Nehemiah',3,32),
('Nehemiah',4,23),
('Nehemiah',5,19),
('Nehemiah',6,19),
('Nehemiah',7,73),
('Nehemiah',8,18),
('Nehemiah',9,38),
('Nehemiah',10,39),
('Nehemiah',11,36),
('Nehemiah',12,47),
('Nehemiah',13,31),
('Esther',1,22),
('Esther',2,23),
('Esther',3,15),
('Esther',4,17),
('Esther',5,14),
('Esther',6,14),
('Esther',7,10),
('Esther',8,17),
('Esther',9,32),
('Esther',10,3),
('Job',1,22),
('Job',2,13),
('Job',3,26),
('Job',4,21),
('Job',5,27),
('Job',6,30),
('Job',7,21),
('Job',8,22),
('Job',9,35),
('Job',10,22),
('Job',11,20),
('Job',12,25),
('Job',13,28),
('Job',14,22),
('Job',15,35),
('Job',16,22),
('Job',17,16),
('Job',18,21),
('Job',19,29),
('Job',20,29),
('Job',21,34),
('Job',22,30),
('Job',23,17),
('Job',24,25),
('Job',25,6),
('Job',26,14),
('Job',27,23),
('Job',28,28),
('Job',29,25),
('Job',30,31),
('Job',31,40),
('Job',32,22),
('Job',33,33),
('Job',34,37),
('Job',35,16),
('Job',36,33),
('Job',37,24),
('Job',38,41),
('Job',39,30),
('Job',40,24),
('Job',41,34),
('Job',42,17),
('Psalms',1,6),
('Psalms',2,12),
('Psalms',3,8),
('Psalms',4,8),
('Psalms',5,12),
('Psalms',6,10),
('Psalms',7,17),
('Psalms',8,9),
('Psalms',9,20),
('Psalms',10,18),
('Psalms',11,7),
('Psalms',12,8),
('Psalms',13,6),
('Psalms',14,7),
('Psalms',15,5),
('Psalms',16,11),
('Psalms',17,15),
('Psalms',18,50),
('Psalms',19,14),
('Psalms',20,9),
('Psalms',21,13),
('Psalms',22,31),
('Psalms',23,6),
('Psalms',24,10),
('Psalms',25,22),
('Psalms',26,12),
('Psalms',27,14),
('Psalms',28,9),
('Psalms',29,11),
('Psalms',30,12),
('Psalms',31,24),
('Psalms',32,11),
('Psalms',33,22),
('Psalms',34,22),
('Psalms',35,28),
('Psalms',36,12),
('Psalms',37,40),
('Psalms',38,22),
('Psalms',39,13),
('Psalms',40,17),
('Psalms',41,13),
('Psalms',42,11),
('Psalms',43,5),
('Psalms',44,26),
('Psalms',45,17),
('Psalms',46,11),
('Psalms',47,9),
('Psalms',48,14),
('Psalms',49,20),
('Psalms',50,23),
('Psalms',51,19),
('Psalms',52,9),
('Psalms',53,6),
('Psalms',54,7),
('Psalms',55,23),
('Psalms',56,13),
('Psalms',57,11),
('Psalms',58,11),
('Psalms',59,17),
('Psalms',60,12),
('Psalms',61,8),
('Psalms',62,12),
('Psalms',63,11),
('Psalms',64,10),
('Psalms',65,13),
('Psalms',66,20),
('Psalms',67,7),
('Psalms',68,35),
('Psalms',69,36),
('Psalms',70,5),
('Psalms',71,24),
('Psalms',72,20),
('Psalms',73,28),
('Psalms',74,23),
('Psalms',75,10),
('Psalms',76,12),
('Psalms',77,20),
('Psalms',78,72),
('Psalms',79,13),
('Psalms',80,19),
('Psalms',81,16),
('Psalms',82,8),
('Psalms',83,18),
('Psalms',84,12),
('Psalms',85,13),
('Psalms',86,17),
('Psalms',87,7),
('Psalms',88,18),
('Psalms',89,52),
('Psalms',90,17),
('Psalms',91,16),
('Psalms',92,15),
('Psalms',93,5),
('Psalms',94,23),
('Psalms',95,11),
('Psalms',96,13),
('Psalms',97,12),
('Psalms',98,9),
('Psalms',99,9),
('Psalms',100,5),
('Psalms',101,8),
('Psalms',102,28),
('Psalms',103,22),
('Psalms',104,35),
('Psalms',105,45),
('Psalms',106,48),
('Psalms',107,43),
('Psalms',108,13),
('Psalms',109,31),
('Psalms',110,7),
('Psalms',111,10),
('Psalms',112,10),
('Psalms',113,9),
('Psalms',114,8),
('Psalms',115,18),
('Psalms',116,19),
('Psalms',117,2),
('Psalms',118,29),
('Psalms',119,176),
('Psalms',120,7),
('Psalms',121,8),
('Psalms',122,9),
('Psalms',123,4),
('Psalms',124,8),
('Psalms',125,5),
('Psalms',126,6),
('Psalms',127,5),
('Psalms',128,6),
('Psalms',129,8),
('Psalms',130,8),
('Psalms',131,3),
('Psalms',132,18),
('Psalms',133,3),
('Psalms',134,3),
('Psalms',135,21),
('Psalms',136,26),
('Psalms',137,9),
('Psalms',138,8),
('Psalms',139,24),
('Psalms',140,13),
('Psalms',141,10),
('Psalms',142,7),
('Psalms',143,12),
('Psalms',144,15),
('Psalms',145,21),
('Psalms',146,10),
('Psalms',147,20),
('Psalms',148,14),
('Psalms',149,9),
('Psalms',150,6),
('Proverbs',1,33),
('Proverbs',2,22),
('Proverbs',3,35),
('Proverbs',4,27),
('Proverbs',5,23),
('Proverbs',6,35),
('Proverbs',7,27),
('Proverbs',8,36),
('Proverbs',9,18),
('Proverbs',10,32),
('Proverbs',11,31),
('Proverbs',12,28),
('Proverbs',13,25),
('Proverbs',14,35),
('Proverbs',15,33),
('Proverbs',16,33),
('Proverbs',17,28),
('Proverbs',18,24),
('Proverbs',19,29),
('Proverbs',20,30),
('Proverbs',21,31),
('Proverbs',22,29),
('Proverbs',23,35),
('Proverbs',24,34),
('Proverbs',25,28),
('Proverbs',26,28),
('Proverbs',27,27),
('Proverbs',28,28),
('Proverbs',29,27),
('Proverbs',30,33),
('Proverbs',31,31),
('Ecclesiastes',1,18),
('Ecclesiastes',2,26),
('Ecclesiastes',3,22),
('Ecclesiastes',4,16),
('Ecclesiastes',5,20),
('Ecclesiastes',6,12),
('Ecclesiastes',7,29),
('Ecclesiastes',8,17),
('Ecclesiastes',9,18),
('Ecclesiastes',10,20),
('Ecclesiastes',11,10),
('Ecclesiastes',12,14),
('Song of Solomon',1,17),
('Song of Solomon',2,17),
('Song of Solomon',3,11),
('Song of Solomon',4,16),
('Song of Solomon',5,16),
('Song of Solomon',6,13),
('Song of Solomon',7,13),
('Song of Solomon',8,14),
('Isaiah',1,31),
('Isaiah',2,22),
('Isaiah',3,26),
('Isaiah',4,6),
('Isaiah',5,30),
('Isaiah',6,13),
('Isaiah',7,25),
('Isaiah',8,22),
('Isaiah',9,21),
('Isaiah',10,34),
('Isaiah',11,16),
('Isaiah',12,6),
('Isaiah',13,22),
('Isaiah',14,32),
('Isaiah',15,9),
('Isaiah',16,14),
('Isaiah',17,14),
('Isaiah',18,7),
('Isaiah',19,25),
('Isaiah',20,6),
('Isaiah',21,17),
('Isaiah',22,25),
('Isaiah',23,18),
('Isaiah',24,23),
('Isaiah',25,12),
('Isaiah',26,21),
('Isaiah',27,13),
('Isaiah',28,29),
('Isaiah',29,24),
('Isaiah',30,33),
('Isaiah',31,9),
('Isaiah',32,20),
('Isaiah',33,24),
('Isaiah',34,17),
('Isaiah',35,10),
('Isaiah',36,22),
('Isaiah',37,38),
('Isaiah',38,22),
('Isaiah',39,8),
('Isaiah',40,31),
('Isaiah',41,29),
('Isaiah',42,25),
('Isaiah',43,28),
('Isaiah',44,28),
('Isaiah',45,25),
('Isaiah',46,13),
('Isaiah',47,15),
('Isaiah',48,22),
('Isaiah',49,26),
('Isaiah',50,11),
('Isaiah',51,23),
('Isaiah',52,15),
('Isaiah',53,12),
('Isaiah',54,17),
('Isaiah',55,13),
('Isaiah',56,12),
('Isaiah',57,21),
('Isaiah',58,14),
('Isaiah',59,21),
('Isaiah',60,22),
('Isaiah',61,11),
('Isaiah',62,12),
('Isaiah',63,19),
('Isaiah',64,12),
('Isaiah',65,25),
('Isaiah',66,24),
('Jeremiah',1,19),
('Jeremiah',2,37),
('Jeremiah',3,25),
('Jeremiah',4,31),
('Jeremiah',5,31),
('Jeremiah',6,30),
('Jeremiah',7,34),
('Jeremiah',8,22),
('Jeremiah',9,26),
('Jeremiah',10,25),
('Jeremiah',11,23),
('Jeremiah',12,17),
('Jeremiah',13,27),
('Jeremiah',14,22),
('Jeremiah',15,21),
('Jeremiah',16,21),
('Jeremiah',17,27),
('Jeremiah',18,23),
('Jeremiah',19,15),
('Jeremiah',20,18),
('Jeremiah',21,14),
('Jeremiah',22,30),
('Jeremiah',23,40),
('Jeremiah',24,10),
('Jeremiah',25,38),
('Jeremiah',26,24),
('Jeremiah',27,22),
('Jeremiah',28,17),
('Jeremiah',29,32),
('Jeremiah',30,24),
('Jeremiah',31,40),
('Jeremiah',32,44),
('Jeremiah',33,26),
('Jeremiah',34,22),
('Jeremiah',35,19),
('Jeremiah',36,32),
('Jeremiah',37,21),
('Jeremiah',38,28),
('Jeremiah',39,18),
('Jeremiah',40,16),
('Jeremiah',41,18),
('Jeremiah',42,22),
('Jeremiah',43,13),
('Jeremiah',44,30),
('Jeremiah',45,5),
('Jeremiah',46,28),
('Jeremiah',47,7),
('Jeremiah',48,47),
('Jeremiah',49,39),
('Jeremiah',50,46),
('Jeremiah',51,64),
('Jeremiah',52,34),
('Lamentations',1,22),
('Lamentations',2,22),
('Lamentations',3,66),
('Lamentations',4,22),
('Lamentations',5,22),
('Ezekiel',1,28),
('Ezekiel',2,10),
('Ezekiel',3,27),
('Ezekiel',4,17),
('Ezekiel',5,17),
('Ezekiel',6,14),
('Ezekiel',7,27),
('Ezekiel',8,18),
('Ezekiel',9,11),
('Ezekiel',10,22),
('Ezekiel',11,25),
('Ezekiel',12,28),
('Ezekiel',13,23),
('Ezekiel',14,23),
('Ezekiel',15,8),
('Ezekiel',16,63),
('Ezekiel',17,24),
('Ezekiel',18,32),
('Ezekiel',19,14),
('Ezekiel',20,49),
('Ezekiel',21,32),
('Ezekiel',22,31),
('Ezekiel',23,49),
('Ezekiel',24,27),
('Ezekiel',25,17),
('Ezekiel',26,21),
('Ezekiel',27,36),
('Ezekiel',28,26),
('Ezekiel',29,21),
('Ezekiel',30,26),
('Ezekiel',31,18),
('Ezekiel',32,32),
('Ezekiel',33,33),
('Ezekiel',34,31),
('Ezekiel',35,15),
('Ezekiel',36,38),
('Ezekiel',37,28),
('Ezekiel',38,23),
('Ezekiel',39,29),
('Ezekiel',40,49),
('Ezekiel',41,26),
('Ezekiel',42,20),
('Ezekiel',43,27),
('Ezekiel',44,31),
('Ezekiel',45,25),
('Ezekiel',46,24),
('Ezekiel',47,23),
('Ezekiel',48,35),
('Daniel',1,21),
('Daniel',2,49),
('Daniel',3,30),
('Daniel',4,37),
('Daniel',5,31),
('Daniel',6,28),
('Daniel',7,28),
('Daniel',8,27),
('Daniel',9,27),
('Daniel',10,21),
('Daniel',11,45),
('Daniel',12,13),
('Hosea',1,11),
('Hosea',2,23),
('Hosea',3,5),
('Hosea',4,19),
('Hosea',5,15),
('Hosea',6,11),
('Hosea',7,16),
('Hosea',8,14),
('Hosea',9,17),
('Hosea',10,15),
('Hosea',11,12),
('Hosea',12,14),
('Hosea',13,16),
('Hosea',14,9),
('Joel',1,20),
('Joel',2,32),
('Joel',3,21),
('Amos',1,15),
('Amos',2,16),
('Amos',3,15),
('Amos',4,13),
('Amos',5,27),
('Amos',6,14),
('Amos',7,17),
('Amos',8,14),
('Amos',9,15),
('Obadiah',1,21),
('Jonah',1,17),
('Jonah',2,10),
('Jonah',3,10),
('Jonah',4,11),
('Micah',1,16),
('Micah',2,13),
('Micah',3,12),
('Micah',4,13),
('Micah',5,15),
('Micah',6,16),
('Micah',7,20),
('Nahum',1,15),
('Nahum',2,13),
('Nahum',3,19),
('Habakkuk',1,17),
('Habakkuk',2,20),
('Habakkuk',3,19),
('Zephaniah',1,18),
('Zephaniah',2,15),
('Zephaniah',3,20),
('Haggai',1,15),
('Haggai',2,23),
('Zechariah',1,21),
('Zechariah',2,13),
('Zechariah',3,10),
('Zechariah',4,14),
('Zechariah',5,11),
('Zechariah',6,15),
('Zechariah',7,14),
('Zechariah',8,23),
('Zechariah',9,17),
('Zechariah',10,12),
('Zechariah',11,17),
('Zechariah',12,14),
('Zechariah',13,9),
('Zechariah',14,21),
('Malachi',1,14),
('Malachi',2,17),
('Malachi',3,18),
('Malachi',4,6),
('Matthew',1,25),
('Matthew',2,23),
('Matthew',3,17),
('Matthew',4,25),
('Matthew',5,48),
('Matthew',6,34),
('Matthew',7,29),
('Matthew',8,34),
('Matthew',9,38),
('Matthew',10,42),
('Matthew',11,30),
('Matthew',12,50),
('Matthew',13,58),
('Matthew',14,36),
('Matthew',15,39),
('Matthew',16,28),
('Matthew',17,27),
('Matthew',18,35),
('Matthew',19,30),
('Matthew',20,34),
('Matthew',21,46),
('Matthew',22,46),
('Matthew',23,39),
('Matthew',24,51),
('Matthew',25,46),
('Matthew',26,75),
('Matthew',27,66),
('Matthew',28,20),
('Mark',1,45),
('Mark',2,28),
('Mark',3,35),
('Mark',4,41),
('Mark',5,43),
('Mark',6,56),
('Mark',7,37),
('Mark',8,38),
('Mark',9,50),
('Mark',10,52),
('Mark',11,33),
('Mark',12,44),
('Mark',13,37),
('Mark',14,72),
('Mark',15,47),
('Mark',16,20),
('Luke',1,80),
('Luke',2,52),
('Luke',3,38),
('Luke',4,44),
('Luke',5,39),
('Luke',6,49),
('Luke',7,50),
('Luke',8,56),
('Luke',9,62),
('Luke',10,42),
('Luke',11,54),
('Luke',12,59),
('Luke',13,35),
('Luke',14,35),
('Luke',15,32),
('Luke',16,31),
('Luke',17,37),
('Luke',18,43),
('Luke',19,48),
('Luke',20,47),
('Luke',21,38),
('Luke',22,71),
('Luke',23,56),
('Luke',24,53),
('John',1,51),
('John',2,25),
('John',3,36),
('John',4,54),
('John',5,47),
('John',6,71),
('John',7,53),
('John',8,59),
('John',9,41),
('John',10,42),
('John',11,57),
('John',12,50),
('John',13,38),
('John',14,31),
('John',15,27),
('John',16,33),
('John',17,26),
('John',18,40),
('John',19,42),
('John',20,31),
('John',21,25),
('Acts',1,26),
('Acts',2,47),
('Acts',3,26),
('Acts',4,37),
('Acts',5,42),
('Acts',6,15),
('Acts',7,60),
('Acts',8,40),
('Acts',9,43),
('Acts',10,48),
('Acts',11,30),
('Acts',12,25),
('Acts',13,52),
('Acts',14,28),
('Acts',15,41),
('Acts',16,40),
('Acts',17,34),
('Acts',18,28),
('Acts',19,41),
('Acts',20,38),
('Acts',21,40),
('Acts',22,30),
('Acts',23,35),
('Acts',24,27),
('Acts',25,27),
('Acts',26,32),
('Acts',27,44),
('Acts',28,31),
('Romans',1,32),
('Romans',2,29),
('Romans',3,31),
('Romans',4,25),
('Romans',5,21),
('Romans',6,23),
('Romans',7,25),
('Romans',8,39),
('Romans',9,33),
('Romans',10,21),
('Romans',11,36),
('Romans',12,21),
('Romans',13,14),
('Romans',14,23),
('Romans',15,33),
('Romans',16,27),
('1 Corinthians',1,31),
('1 Corinthians',2,16),
('1 Corinthians',3,23),
('1 Corinthians',4,21),
('1 Corinthians',5,13),
('1 Corinthians',6,20),
('1 Corinthians',7,40),
('1 Corinthians',8,13),
('1 Corinthians',9,27),
('1 Corinthians',10,33),
('1 Corinthians',11,34),
('1 Corinthians',12,31),
('1 Corinthians',13,13),
('1 Corinthians',14,40),
('1 Corinthians',15,58),
('1 Corinthians',16,24),
('2 Corinthians',1,24),
('2 Corinthians',2,17),
('2 Corinthians',3,18),
('2 Corinthians',4,18),
('2 Corinthians',5,21),
('2 Corinthians',6,18),
('2 Corinthians',7,16),
('2 Corinthians',8,24),
('2 Corinthians',9,15),
('2 Corinthians',10,18),
('2 Corinthians',11,33),
('2 Corinthians',12,21),
('2 Corinthians',13,14),
('Galatians',1,24),
('Galatians',2,21),
('Galatians',3,29),
('Galatians',4,31),
('Galatians',5,26),
('Galatians',6,18),
('Ephesians',1,23),
('Ephesians',2,22),
('Ephesians',3,21),
('Ephesians',4,32),
('Ephesians',5,33),
('Ephesians',6,24),
('Philippians',1,30),
('Philippians',2,30),
('Philippians',3,21),
('Philippians',4,23),
('Colossians',1,29),
('Colossians',2,23),
('Colossians',3,25),
('Colossians',4,18),
('1 Thessalonians',1,10),
('1 Thessalonians',2,20),
('1 Thessalonians',3,13),
('1 Thessalonians',4,18),
('1 Thessalonians',5,28),
('2 Thessalonians',1,12),
('2 Thessalonians',2,17),
('2 Thessalonians',3,18),
('1 Timothy',1,20),
('1 Timothy',2,15),
('1 Timothy',3,16),
('1 Timothy',4,16),
('1 Timothy',5,25),
('1 Timothy',6,21),
('2 Timothy',1,18),
('2 Timothy',2,26),
('2 Timothy',3,17),
('2 Timothy',4,22),
('Titus',1,16),
('Titus',2,15),
('Titus',3,15),
('Philemon',1,25),
('Hebrews',1,14),
('Hebrews',2,18),
('Hebrews',3,19),
('Hebrews',4,16),
('Hebrews',5,14),
('Hebrews',6,20),
('Hebrews',7,28),
('Hebrews',8,13),
('Hebrews',9,28),
('Hebrews',10,39),
('Hebrews',11,40),
('Hebrews',12,29),
('Hebrews',13,25),
('James',1,27),
('James',2,26),
('James',3,18),
('James',4,17),
('James',5,20),
('1 Peter',1,25),
('1 Peter',2,25),
('1 Peter',3,22),
('1 Peter',4,19),
('1 Peter',5,14),
('2 Peter',1,21),
('2 Peter',2,22),
('2 Peter',3,18),
('1 John',1,10),
('1 John',2,29),
('1 John',3,24),
('1 John',4,21),
('1 John',5,21),
('2 John',1,13),
('3 John',1,14),
('Jude',1,25),
('Revelation',1,20),
('Revelation',2,29),
('Revelation',3,22),
('Revelation',4,11),
('Revelation',5,14),
('Revelation',6,17),
('Revelation',7,17),
('Revelation',8,13),
('Revelation',9,21),
('Revelation',10,11),
('Revelation',11,19),
('Revelation',12,17),
('Revelation',13,18),
('Revelation',14,20),
('Revelation',15,8),
('Revelation',16,21),
('Revelation',17,18),
('Revelation',18,24),
('Revelation',19,21),
('Revelation',20,15),
('Revelation',21,27),
('Revelation',22,21)
on conflict (book,chapter) do update set verses=excluded.verses;
-- ============================================================================
-- UPSHIFTS TOGETHER: group Bible reading (Supabase / Postgres). Builds on MANNA (run the MANNA part first).
-- A group points at an existing reading plan by its id (plans.json is the one source of truth); no plan,
-- schedule or passage is copied here. Each member's progress is their own row; nobody can mark anyone else's.
-- ============================================================================

create table if not exists public.together_groups (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  description text not null default '' check (char_length(description) <= 400),
  cover_url text check (cover_url is null or cover_url ~ '^https?://'),
  plan_id text not null check (plan_id ~ '^[a-z0-9][a-z0-9-]{0,63}$'),
  plan_days int not null check (plan_days between 1 and 1500),
  start_date date not null,
  owner uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.together_members (
  group_id uuid not null references public.together_groups (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'member' check (role in ('admin', 'member')),
  display_name text not null default 'Reader' check (char_length(display_name) between 1 and 40),
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);
create index if not exists together_members_user on public.together_members (user_id);

create table if not exists public.together_invites (
  code text primary key check (code ~ '^[A-HJ-NP-Z2-9]{10}$'),
  group_id uuid not null references public.together_groups (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  uses int not null default 0
);
create index if not exists together_invites_group on public.together_invites (group_id);

create table if not exists public.together_progress (
  group_id uuid not null,
  user_id uuid not null,
  day_index int not null check (day_index >= 0),
  done_at timestamptz not null default now(),
  primary key (group_id, user_id, day_index),
  foreign key (group_id, user_id) references public.together_members (group_id, user_id) on delete cascade
);

alter table public.together_groups enable row level security;
alter table public.together_members enable row level security;
alter table public.together_invites enable row level security;
alter table public.together_progress enable row level security;

-- membership check that does not recurse through the policies
create or replace function public._together_is_member(p_group uuid, p_admin boolean default false) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.together_members where group_id = p_group and user_id = auth.uid() and (not p_admin or role = 'admin'))
$$;

drop policy if exists "members read group" on public.together_groups;
create policy "members read group" on public.together_groups for select to authenticated using (public._together_is_member(id));
drop policy if exists "members read members" on public.together_members;
create policy "members read members" on public.together_members for select to authenticated using (public._together_is_member(group_id));
drop policy if exists "admins read invites" on public.together_invites;
create policy "admins read invites" on public.together_invites for select to authenticated using (public._together_is_member(group_id, true));
drop policy if exists "members read progress" on public.together_progress;
create policy "members read progress" on public.together_progress for select to authenticated using (public._together_is_member(group_id));

grant select on public.together_groups, public.together_members, public.together_invites, public.together_progress to authenticated;
revoke insert, update, delete, truncate on public.together_groups, public.together_members, public.together_invites, public.together_progress from anon, authenticated;

-- a 10-character invitation code from an alphabet without look-alikes (I/O/1/0): 32^10 = 10^15 possibilities
create or replace function public._together_code() returns text language plpgsql as $$
declare a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; b bytea := gen_random_bytes(10); s text := ''; i int;
begin
  for i in 0..9 loop s := s || substr(a, (get_byte(b, i) % 32) + 1, 1); end loop;
  return s;
end $$;

create or replace function public._together_name(p text) returns text language sql immutable as $$
  select left(coalesce(nullif(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')), ''), 'Reader'), 40)
$$;

-- today's day of the plan for this reader (their own time zone from MANNA, else UTC)
create or replace function public._together_today(p_uid uuid) returns date language sql stable as $$
  select (now() at time zone coalesce((select tz from public.manna_profiles where user_id = p_uid), 'UTC'))::date
$$;

-- ---------- create ----------
create or replace function public.together_create(p_name text, p_description text, p_plan text, p_days int, p_start date, p_display text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid; c text; n int := 0;
begin
  if p_start is null or p_start < public._together_today(uid) - 365 or p_start > public._together_today(uid) + 365 then
    raise exception 'Choose a start date within a year from today.';
  end if;
  if (select count(*) from public.together_members where user_id = uid) >= 50 then raise exception 'You are already in 50 groups.'; end if;
  insert into public.together_groups (name, description, plan_id, plan_days, start_date, owner)
    values (btrim(p_name), btrim(coalesce(p_description, '')), p_plan, p_days, p_start, uid) returning id into g;
  insert into public.together_members (group_id, user_id, role, display_name) values (g, uid, 'admin', public._together_name(p_display));
  loop
    c := public._together_code(); n := n + 1;
    begin insert into public.together_invites (code, group_id, created_by) values (c, g, uid); exit;
    exception when unique_violation then if n > 5 then raise; end if; end;
  end loop;
  return jsonb_build_object('group_id', g, 'code', c);
end $$;

-- ---------- invitations ----------
create or replace function public.together_invite(p_group uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); c text; n int := 0;
begin
  if not public._together_is_member(p_group, true) then raise exception 'Only a group admin can make invitations.'; end if;
  loop
    c := public._together_code(); n := n + 1;
    begin insert into public.together_invites (code, group_id, created_by) values (c, p_group, uid); exit;
    exception when unique_violation then if n > 5 then raise; end if; end;
  end loop;
  return jsonb_build_object('code', c);
end $$;

create or replace function public.together_revoke(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g uuid;
begin
  perform public._manna_uid();
  select group_id into g from public.together_invites where code = upper(p_code);
  if g is null or not public._together_is_member(g, true) then raise exception 'Only a group admin can cancel this invitation.'; end if;
  update public.together_invites set revoked_at = coalesce(revoked_at, now()) where code = upper(p_code);
  return jsonb_build_object('ok', true);
end $$;

-- what an invitation is for, before joining (signed-in readers only)
create or replace function public.together_peek(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare i public.together_invites; gr public.together_groups;
begin
  perform public._manna_uid();
  select * into i from public.together_invites where code = upper(btrim(p_code));
  if not found or i.revoked_at is not null then return jsonb_build_object('ok', false, 'error', 'This invitation is not valid any more. Ask the group admin for a new link.'); end if;
  select * into gr from public.together_groups where id = i.group_id;
  return jsonb_build_object('ok', true, 'group_id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'plan_id', gr.plan_id,
    'start_date', gr.start_date, 'members', (select count(*) from public.together_members where group_id = gr.id), 'member', public._together_is_member(gr.id));
end $$;

create or replace function public.together_join(p_code text, p_display text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); i public.together_invites; n int;
begin
  select * into i from public.together_invites where code = upper(btrim(p_code)) for update;
  if not found or i.revoked_at is not null then return jsonb_build_object('ok', false, 'error', 'This invitation is not valid any more. Ask the group admin for a new link.'); end if;
  if (select count(*) from public.together_members where group_id = i.group_id) >= 500 then return jsonb_build_object('ok', false, 'error', 'This group is full.'); end if;
  insert into public.together_members (group_id, user_id, display_name) values (i.group_id, uid, public._together_name(p_display)) on conflict do nothing;
  get diagnostics n = row_count;
  if n > 0 then update public.together_invites set uses = uses + 1 where code = i.code; end if;
  return jsonb_build_object('ok', true, 'group_id', i.group_id, 'already', n = 0);
end $$;

-- ---------- membership ----------
create or replace function public.together_leave(p_group uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); was_admin boolean; nxt uuid;
begin
  select role = 'admin' into was_admin from public.together_members where group_id = p_group and user_id = uid;
  if was_admin is null then return jsonb_build_object('ok', true); end if;
  delete from public.together_members where group_id = p_group and user_id = uid;
  if not exists (select 1 from public.together_members where group_id = p_group) then
    delete from public.together_groups where id = p_group;
  elsif was_admin and not exists (select 1 from public.together_members where group_id = p_group and role = 'admin') then
    select user_id into nxt from public.together_members where group_id = p_group order by joined_at limit 1;
    update public.together_members set role = 'admin' where group_id = p_group and user_id = nxt;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.together_manage(p_group uuid, p_user uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if not public._together_is_member(p_group, true) then raise exception 'Only a group admin can manage members.'; end if;
  if p_user = uid then raise exception 'Use Leave group for yourself.'; end if;
  if p_action = 'remove' then delete from public.together_members where group_id = p_group and user_id = p_user;
  elsif p_action = 'admin' then update public.together_members set role = 'admin' where group_id = p_group and user_id = p_user;
  elsif p_action = 'member' then update public.together_members set role = 'member' where group_id = p_group and user_id = p_user;
  else raise exception 'Unknown action'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.together_update(p_group uuid, p_name text, p_description text, p_cover text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._manna_uid();
  if not public._together_is_member(p_group, true) then raise exception 'Only a group admin can change the group.'; end if;
  update public.together_groups set name = coalesce(nullif(btrim(p_name), ''), name), description = coalesce(btrim(p_description), description),
    cover_url = case when p_cover = '' then null else coalesce(p_cover, cover_url) end where id = p_group;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.together_set_name(p_display text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  update public.together_members set display_name = public._together_name(p_display) where user_id = uid;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- progress: only your own ----------
create or replace function public.together_mark(p_group uuid, p_days int[], p_done boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); gr public.together_groups;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  select * into gr from public.together_groups where id = p_group;
  if p_done then
    insert into public.together_progress (group_id, user_id, day_index)
      select p_group, uid, d from unnest(coalesce(p_days, '{}')) d where d between 0 and gr.plan_days - 1
      on conflict do nothing;
  else
    delete from public.together_progress where group_id = p_group and user_id = uid and day_index = any (coalesce(p_days, '{}'));
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- what the app shows ----------
create or replace function public.together_my_groups() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); t date := public._together_today(uid);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', g.id, 'name', g.name, 'cover_url', g.cover_url, 'plan_id', g.plan_id, 'plan_days', g.plan_days, 'start_date', g.start_date,
      'today', (t - g.start_date), 'role', m.role,
      'members', (select count(*) from public.together_members x where x.group_id = g.id),
      'done_today', (select count(*) from public.together_progress p where p.group_id = g.id and p.day_index = t - g.start_date),
      'my_done', (select count(*) from public.together_progress p where p.group_id = g.id and p.user_id = uid)) order by g.created_at desc)
    from public.together_members m join public.together_groups g on g.id = m.group_id where m.user_id = uid), '[]'::jsonb);
end $$;

create or replace function public.together_dashboard(p_group uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); gr public.together_groups; t date; ti int; admin boolean;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  select * into gr from public.together_groups where id = p_group;
  t := public._together_today(uid); ti := t - gr.start_date; admin := public._together_is_member(p_group, true);
  return jsonb_build_object(
    'group', jsonb_build_object('id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'plan_id', gr.plan_id,
       'plan_days', gr.plan_days, 'start_date', gr.start_date, 'today', ti),
    'me', uid, 'admin', admin,
    'members', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id', m.user_id, 'name', m.display_name, 'role', m.role, 'joined_at', m.joined_at,
        'done', (select count(*) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id),
        'days', coalesce((select jsonb_agg(p.day_index order by p.day_index) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id), '[]'::jsonb),
        'today_done', exists (select 1 from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id and p.day_index = ti),
        'reading_now', coalesce((select mp.last_beat > now() - interval '2 minutes' from public.manna_profiles mp where mp.user_id = m.user_id), false),
        'last_done', (select max(done_at) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id))
      order by m.role, m.joined_at) from public.together_members m where m.group_id = gr.id), '[]'::jsonb),
    'invites', case when admin then coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'uses', i.uses, 'created_at', i.created_at) order by i.created_at desc)
        from public.together_invites i where i.group_id = gr.id and i.revoked_at is null), '[]'::jsonb) else '[]'::jsonb end,
    'stamp', (select greatest(max(p.done_at), max(m.joined_at)) from public.together_members m left join public.together_progress p on p.group_id = m.group_id and p.user_id = m.user_id where m.group_id = gr.id)
  );
end $$;

revoke all on function public._together_is_member(uuid, boolean), public._together_code(), public._together_name(text), public._together_today(uuid) from public, anon, authenticated;
grant execute on function public._together_is_member(uuid, boolean) to authenticated;   -- used inside the row policies
revoke all on function public.together_create(text, text, text, int, date, text), public.together_invite(uuid), public.together_revoke(text), public.together_peek(text),
  public.together_join(text, text), public.together_leave(uuid), public.together_manage(uuid, uuid, text), public.together_update(uuid, text, text, text),
  public.together_set_name(text), public.together_mark(uuid, int[], boolean), public.together_my_groups(), public.together_dashboard(uuid) from public, anon;
grant execute on function public.together_create(text, text, text, int, date, text), public.together_invite(uuid), public.together_revoke(text), public.together_peek(text),
  public.together_join(text, text), public.together_leave(uuid), public.together_manage(uuid, uuid, text), public.together_update(uuid, text, text, text),
  public.together_set_name(text), public.together_mark(uuid, int[], boolean), public.together_my_groups(), public.together_dashboard(uuid) to authenticated;

-- ---------- group cover pictures (Supabase Storage) ----------
-- Public bucket; only a group's admins may upload into the folder named after the group id.
do $$
begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('group-covers', 'group-covers', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
      on conflict (id) do update set public = true, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];
    drop policy if exists "group admins add covers" on storage.objects;
    create policy "group admins add covers" on storage.objects for insert to authenticated
      with check (bucket_id = 'group-covers' and public._together_is_member(((storage.foldername(name))[1])::uuid, true));
    drop policy if exists "group admins change covers" on storage.objects;
    create policy "group admins change covers" on storage.objects for update to authenticated
      using (bucket_id = 'group-covers' and public._together_is_member(((storage.foldername(name))[1])::uuid, true));
    drop policy if exists "anyone sees covers" on storage.objects;
    create policy "anyone sees covers" on storage.objects for select using (bucket_id = 'group-covers');
  end if;
end $$;
-- ============================================================================
-- ACCOUNTS: an Upshifts profile (username, name, photo) for everything beyond reading the Bible.
-- Signing up: email + username -> a 6-digit code to the email -> the profile with a photo.
-- The username is unique. Age group, country, language, church, role and bio stay private to the owner.
-- MANNA and Upshifts Together refuse anyone who has not made a profile.
-- ============================================================================

create table if not exists public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9._]{3,20}$'),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 40),
  photo_url text check (photo_url is null or photo_url ~ '^https?://'),
  bio text not null default '' check (char_length(bio) <= 300),
  age_group text not null default '' check (char_length(age_group) <= 30),
  country text not null default '' check (char_length(country) <= 60),
  lang text not null default '' check (char_length(lang) <= 30),
  church text not null default '' check (char_length(church) <= 80),
  role text not null default '' check (char_length(role) <= 40),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
drop policy if exists "own account" on public.profiles;
create policy "own account" on public.profiles for select to authenticated using (user_id = (select auth.uid()));
grant select on public.profiles to authenticated;
revoke insert, update, delete, truncate on public.profiles from anon, authenticated;

-- is a username free? (asked while signing up, before the email is verified)
create or replace function public.username_available(p_username text) returns boolean
language sql stable security definer set search_path = public as $$
  select lower(btrim(coalesce(p_username, ''))) ~ '^[a-z0-9._]{3,20}$'
     and lower(btrim(p_username)) not in ('admin', 'upshifts', 'support', 'moderator', 'official', 'root', 'system')
     and not exists (select 1 from public.profiles where username = lower(btrim(p_username)) and user_id is distinct from auth.uid())
$$;

create or replace function public.profile_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in' using errcode = '28000'; end if;
  return (select to_jsonb(p) - 'user_id' from public.profiles p where user_id = u);
end $$;

create or replace function public.profile_save(p_username text, p_display text, p_photo text, p_bio text, p_age text, p_country text, p_lang text, p_church text, p_role text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); un text := lower(btrim(coalesce(p_username, '')));
begin
  if u is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if not public.username_available(un) then
    return jsonb_build_object('ok', false, 'error', case when un !~ '^[a-z0-9._]{3,20}$' then 'Choose a username of 3 to 20 letters, numbers, dots or underscores.' else '@' || un || ' is taken. Try another username.' end);
  end if;
  if char_length(btrim(coalesce(p_display, ''))) not between 1 and 40 then return jsonb_build_object('ok', false, 'error', 'Enter your name (up to 40 letters).'); end if;
  if p_photo is not null and p_photo <> '' and p_photo !~ '^https?://' then return jsonb_build_object('ok', false, 'error', 'That photo could not be used.'); end if;
  begin
    insert into public.profiles as x (user_id, username, display_name, photo_url, bio, age_group, country, lang, church, role)
    values (u, un, btrim(p_display), nullif(p_photo, ''), left(btrim(coalesce(p_bio, '')), 300), left(coalesce(p_age, ''), 30), left(btrim(coalesce(p_country, '')), 60),
            left(coalesce(p_lang, ''), 30), left(btrim(coalesce(p_church, '')), 80), left(coalesce(p_role, ''), 40))
    on conflict (user_id) do update set username = excluded.username, display_name = excluded.display_name,
      photo_url = case when p_photo is null then x.photo_url else excluded.photo_url end,
      bio = excluded.bio, age_group = excluded.age_group, country = excluded.country, lang = excluded.lang, church = excluded.church, role = excluded.role, updated_at = now();
  exception when unique_violation then
    return jsonb_build_object('ok', false, 'error', '@' || un || ' is taken. Try another username.');
  end;
  -- the name shown in reading groups follows the profile
  update public.together_members set display_name = left(btrim(p_display), 40) where user_id = u;
  return jsonb_build_object('ok', true, 'profile', public.profile_get());
end $$;

create or replace function public.profile_delete() returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in' using errcode = '28000'; end if;
  delete from public.profiles where user_id = u;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.username_available(text), public.profile_get(), public.profile_save(text, text, text, text, text, text, text, text, text), public.profile_delete() from public, anon;
grant execute on function public.username_available(text) to anon, authenticated;
grant execute on function public.profile_get(), public.profile_save(text, text, text, text, text, text, text, text, text), public.profile_delete() to authenticated;

-- MANNA and Together need a profile: the one helper every one of their functions starts with checks it
create or replace function public._manna_uid() returns uuid language plpgsql stable set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if not exists (select 1 from public.profiles where user_id = u) then raise exception 'Create your Upshifts account first.' using errcode = '28000'; end if;
  return u;
end $$;
revoke all on function public._manna_uid() from public, anon, authenticated;

-- reading groups show each member's photo and username
create or replace function public.together_dashboard(p_group uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); gr public.together_groups; t date; ti int; admin boolean;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  select * into gr from public.together_groups where id = p_group;
  t := public._together_today(uid); ti := t - gr.start_date; admin := public._together_is_member(p_group, true);
  return jsonb_build_object(
    'group', jsonb_build_object('id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'plan_id', gr.plan_id,
       'plan_days', gr.plan_days, 'start_date', gr.start_date, 'today', ti),
    'me', uid, 'admin', admin,
    'members', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id', m.user_id, 'name', coalesce(pf.display_name, m.display_name), 'username', pf.username, 'photo', pf.photo_url, 'role', m.role, 'joined_at', m.joined_at,
        'done', (select count(*) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id),
        'days', coalesce((select jsonb_agg(p.day_index order by p.day_index) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id), '[]'::jsonb),
        'today_done', exists (select 1 from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id and p.day_index = ti),
        'reading_now', coalesce((select mp.last_beat > now() - interval '2 minutes' from public.manna_profiles mp where mp.user_id = m.user_id), false),
        'last_done', (select max(done_at) from public.together_progress p where p.group_id = gr.id and p.user_id = m.user_id))
      order by m.role, m.joined_at) from public.together_members m left join public.profiles pf on pf.user_id = m.user_id where m.group_id = gr.id), '[]'::jsonb),
    'invites', case when admin then coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'uses', i.uses, 'created_at', i.created_at) order by i.created_at desc)
        from public.together_invites i where i.group_id = gr.id and i.revoked_at is null), '[]'::jsonb) else '[]'::jsonb end,
    'stamp', (select greatest(max(p.done_at), max(m.joined_at)) from public.together_members m left join public.together_progress p on p.group_id = m.group_id and p.user_id = m.user_id where m.group_id = gr.id)
  );
end $$;

-- profile photos: public pictures, each person writes only into their own folder
do $$
begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('avatars', 'avatars', true, 1048576, array['image/jpeg', 'image/png', 'image/webp'])
      on conflict (id) do update set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];
    drop policy if exists "own avatar add" on storage.objects;
    create policy "own avatar add" on storage.objects for insert to authenticated
      with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
    drop policy if exists "own avatar change" on storage.objects;
    create policy "own avatar change" on storage.objects for update to authenticated
      using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
    drop policy if exists "anyone sees avatars" on storage.objects;
    create policy "anyone sees avatars" on storage.objects for select using (bucket_id = 'avatars');
  end if;
end $$;
-- ============================================================================
-- PRAY TOGETHER: prayer circles for the Prayer Room (Supabase / Postgres). Builds on UPSHIFTS TOGETHER.
-- A circle is a Together group of kind 'prayer', so it shares the same members, invitation codes and join link.
-- Members share prayer requests, say "I prayed" (once a day each), mark them answered, and plan group fasts that each
-- member joins, starts and completes. All writes go through the functions below; members can only read their circles.
-- Additive only: nothing existing is dropped.
-- ============================================================================

alter table public.together_groups add column if not exists kind text not null default 'reading';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'together_groups_kind_check') then
    alter table public.together_groups add constraint together_groups_kind_check check (kind in ('reading', 'prayer'));
  end if;
end $$;

create table if not exists public.prayer_items (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.together_groups (id) on delete cascade,
  author uuid not null references auth.users (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 140),
  body text not null default '' check (char_length(body) <= 2000),
  status text not null default 'open' check (status in ('open', 'answered')),
  answer text not null default '' check (char_length(answer) <= 2000),
  answered_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists prayer_items_group on public.prayer_items (group_id, created_at desc);

create table if not exists public.prayer_amens (
  item_id uuid not null references public.prayer_items (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  at timestamptz not null default now(),
  primary key (item_id, user_id, day)
);

create table if not exists public.group_fasts (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.together_groups (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 80),
  fast_type text not null default 'water' check (fast_type ~ '^[a-z]{2,12}$'),
  starts_at timestamptz not null,
  hours int not null check (hours between 1 and 1000),
  focus text not null default '' check (char_length(focus) <= 400),
  created_at timestamptz not null default now()
);
create index if not exists group_fasts_group on public.group_fasts (group_id, starts_at desc);

create table if not exists public.fast_joins (
  fast_id uuid not null references public.group_fasts (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'joined' check (status in ('joined', 'fasting', 'done')),
  started_at timestamptz,
  ended_at timestamptz,
  primary key (fast_id, user_id)
);

alter table public.prayer_items enable row level security;
alter table public.prayer_amens enable row level security;
alter table public.group_fasts enable row level security;
alter table public.fast_joins enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'prayer_items' and policyname = 'members read prayers') then
    create policy "members read prayers" on public.prayer_items for select to authenticated using (public._together_is_member(group_id)); end if;
  if not exists (select 1 from pg_policies where tablename = 'group_fasts' and policyname = 'members read fasts') then
    create policy "members read fasts" on public.group_fasts for select to authenticated using (public._together_is_member(group_id)); end if;
end $$;
grant select on public.prayer_items, public.group_fasts to authenticated;
revoke insert, update, delete, truncate on public.prayer_items, public.prayer_amens, public.group_fasts, public.fast_joins from anon, authenticated;
revoke select on public.prayer_amens, public.fast_joins from anon, authenticated;

-- the group a prayer or fast belongs to, for the membership checks
create or replace function public._prayer_group(p_item uuid) returns uuid language sql stable security definer set search_path = public as $$ select group_id from public.prayer_items where id = p_item $$;
create or replace function public._fast_group(p_fast uuid) returns uuid language sql stable security definer set search_path = public as $$ select group_id from public.group_fasts where id = p_fast $$;

-- ---------- circles ----------
create or replace function public.prayer_circle_create(p_name text, p_description text, p_display text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid; c text; n int := 0;
begin
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 60 then raise exception 'Give the circle a name (up to 60 letters).'; end if;
  if (select count(*) from public.together_members where user_id = uid) >= 50 then raise exception 'You are already in 50 groups.'; end if;
  insert into public.together_groups (name, description, plan_id, plan_days, start_date, owner, kind)
    values (btrim(p_name), left(btrim(coalesce(p_description, '')), 400), 'prayer', 1, public._together_today(uid), uid, 'prayer') returning id into g;
  insert into public.together_members (group_id, user_id, role, display_name) values (g, uid, 'admin', public._together_name(p_display));
  loop
    c := public._together_code(); n := n + 1;
    begin insert into public.together_invites (code, group_id, created_by) values (c, g, uid); exit;
    exception when unique_violation then if n > 5 then raise; end if; end;
  end loop;
  return jsonb_build_object('group_id', g, 'code', c);
end $$;

create or replace function public.prayer_circle(p_group uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); gr public.together_groups; t date := public._together_today(uid); admin boolean;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  select * into gr from public.together_groups where id = p_group;
  admin := public._together_is_member(p_group, true);
  return jsonb_build_object(
    'group', jsonb_build_object('id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'kind', gr.kind),
    'me', uid, 'admin', admin, 'now', now(),
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(pr.display_name, m.display_name), 'username', pr.username,
        'photo', pr.photo_url, 'role', m.role, 'joined_at', m.joined_at) order by m.role, m.joined_at)
      from public.together_members m left join public.profiles pr on pr.user_id = m.user_id where m.group_id = gr.id), '[]'::jsonb),
    'prayers', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title, 'body', i.body, 'status', i.status, 'answer', i.answer,
        'answered_at', i.answered_at, 'created_at', i.created_at, 'author', i.author,
        'author_name', coalesce((select display_name from public.profiles where user_id = i.author), (select display_name from public.together_members where group_id = gr.id and user_id = i.author), 'A member'),
        'mine', i.author = uid,
        'amens', (select count(*) from public.prayer_amens a where a.item_id = i.id),
        'today', (select count(*) from public.prayer_amens a where a.item_id = i.id and a.day = t),
        'prayed_by', (select count(distinct a.user_id) from public.prayer_amens a where a.item_id = i.id),
        'i_prayed_today', exists (select 1 from public.prayer_amens a where a.item_id = i.id and a.user_id = uid and a.day = t))
      order by (i.status = 'answered'), coalesce(i.answered_at, i.created_at) desc) from public.prayer_items i where i.group_id = gr.id), '[]'::jsonb),
    'fasts', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'title', f.title, 'type', f.fast_type, 'starts_at', f.starts_at, 'hours', f.hours,
        'focus', f.focus, 'created_by', f.created_by, 'mine', f.created_by = uid,
        'joined', (select count(*) from public.fast_joins j where j.fast_id = f.id),
        'fasting', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'fasting'),
        'done', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'done'),
        'people', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(pr.display_name, m.display_name), 'status', j.status) order by j.status)
            from public.fast_joins j join public.together_members m on m.group_id = gr.id and m.user_id = j.user_id left join public.profiles pr on pr.user_id = j.user_id where j.fast_id = f.id), '[]'::jsonb),
        'my', (select jsonb_build_object('status', j.status, 'started_at', j.started_at, 'ended_at', j.ended_at) from public.fast_joins j where j.fast_id = f.id and j.user_id = uid))
      order by f.starts_at desc) from public.group_fasts f where f.group_id = gr.id and f.starts_at + make_interval(hours => f.hours) > now() - interval '60 days'), '[]'::jsonb),
    'invites', case when admin then coalesce((select jsonb_agg(jsonb_build_object('code', v.code, 'uses', v.uses) order by v.created_at desc)
        from public.together_invites v where v.group_id = gr.id and v.revoked_at is null), '[]'::jsonb) else '[]'::jsonb end
  );
end $$;

-- ---------- prayers ----------
create or replace function public.prayer_add(p_group uuid, p_title text, p_body text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); id uuid;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  if char_length(btrim(coalesce(p_title, ''))) not between 1 and 140 then raise exception 'Give the prayer a title (up to 140 letters).'; end if;
  if (select count(*) from public.prayer_items where group_id = p_group and author = uid and created_at > now() - interval '1 day') >= 30 then raise exception 'That is a lot of prayers for one day. Try again tomorrow.'; end if;
  insert into public.prayer_items (group_id, author, title, body) values (p_group, uid, btrim(p_title), left(btrim(coalesce(p_body, '')), 2000)) returning prayer_items.id into id;
  return jsonb_build_object('ok', true, 'id', id);
end $$;

create or replace function public.prayer_amen(p_item uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid := public._prayer_group(p_item); t date := public._together_today(uid); n int;
begin
  if g is null or not public._together_is_member(g) then raise exception 'You are not in this circle.'; end if;
  delete from public.prayer_amens where item_id = p_item and user_id = uid and day = t; get diagnostics n = row_count;
  if n = 0 then insert into public.prayer_amens (item_id, user_id, day) values (p_item, uid, t); end if;
  return jsonb_build_object('ok', true, 'prayed', n = 0);
end $$;

create or replace function public.prayer_answer(p_item uuid, p_answer text, p_reopen boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); i public.prayer_items;
begin
  select * into i from public.prayer_items where id = p_item;
  if not found or not public._together_is_member(i.group_id) then raise exception 'You are not in this circle.'; end if;
  if i.author <> uid and not public._together_is_member(i.group_id, true) then raise exception 'Only the person who shared it, or a circle admin, can do that.'; end if;
  if p_reopen then update public.prayer_items set status = 'open', answer = '', answered_at = null where id = p_item;
  else update public.prayer_items set status = 'answered', answer = left(btrim(coalesce(p_answer, '')), 2000), answered_at = now() where id = p_item; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.prayer_remove(p_item uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); i public.prayer_items;
begin
  select * into i from public.prayer_items where id = p_item;
  if not found then return jsonb_build_object('ok', true); end if;
  if not public._together_is_member(i.group_id) or (i.author <> uid and not public._together_is_member(i.group_id, true)) then raise exception 'Only the person who shared it, or a circle admin, can remove it.'; end if;
  delete from public.prayer_items where id = p_item;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- group fasts ----------
create or replace function public.fast_create(p_group uuid, p_title text, p_type text, p_starts timestamptz, p_hours int, p_focus text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); id uuid;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  if char_length(btrim(coalesce(p_title, ''))) not between 1 and 80 then raise exception 'Give the fast a name (up to 80 letters).'; end if;
  if p_hours is null or p_hours not between 1 and 1000 then raise exception 'Choose how many hours the fast lasts.'; end if;
  if p_starts is null or p_starts < now() - interval '7 days' or p_starts > now() + interval '366 days' then raise exception 'Choose a start time within the next year.'; end if;
  if coalesce(p_type, '') !~ '^[a-z]{2,12}$' then p_type := 'custom'; end if;
  insert into public.group_fasts (group_id, created_by, title, fast_type, starts_at, hours, focus)
    values (p_group, uid, btrim(p_title), p_type, p_starts, p_hours, left(btrim(coalesce(p_focus, '')), 400)) returning group_fasts.id into id;
  insert into public.fast_joins (fast_id, user_id) values (id, uid);
  return jsonb_build_object('ok', true, 'id', id);
end $$;

-- p_action: join, start, done, leave
create or replace function public.fast_mark(p_fast uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid := public._fast_group(p_fast);
begin
  if g is null or not public._together_is_member(g) then raise exception 'You are not in this circle.'; end if;
  if p_action = 'leave' then delete from public.fast_joins where fast_id = p_fast and user_id = uid; return jsonb_build_object('ok', true); end if;
  insert into public.fast_joins (fast_id, user_id) values (p_fast, uid) on conflict do nothing;
  if p_action = 'start' then update public.fast_joins set status = 'fasting', started_at = now(), ended_at = null where fast_id = p_fast and user_id = uid;
  elsif p_action = 'done' then update public.fast_joins set status = 'done', started_at = coalesce(started_at, now()), ended_at = now() where fast_id = p_fast and user_id = uid;
  elsif p_action <> 'join' then raise exception 'Unknown action.'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.fast_remove(p_fast uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); f public.group_fasts;
begin
  select * into f from public.group_fasts where id = p_fast;
  if not found then return jsonb_build_object('ok', true); end if;
  if not public._together_is_member(f.group_id) or (f.created_by <> uid and not public._together_is_member(f.group_id, true)) then raise exception 'Only the person who planned it, or a circle admin, can remove it.'; end if;
  delete from public.group_fasts where id = p_fast;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- Together reports the kind of each group, so reading groups and prayer circles each show in their own place ----------
create or replace function public.together_peek(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare i public.together_invites; gr public.together_groups;
begin
  perform public._manna_uid();
  select * into i from public.together_invites where code = upper(btrim(p_code));
  if not found or i.revoked_at is not null then return jsonb_build_object('ok', false, 'error', 'This invitation is not valid any more. Ask the group admin for a new link.'); end if;
  select * into gr from public.together_groups where id = i.group_id;
  return jsonb_build_object('ok', true, 'group_id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'plan_id', gr.plan_id,
    'start_date', gr.start_date, 'kind', gr.kind, 'members', (select count(*) from public.together_members where group_id = gr.id), 'member', public._together_is_member(gr.id));
end $$;

create or replace function public.together_my_groups() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); t date := public._together_today(uid);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', g.id, 'name', g.name, 'cover_url', g.cover_url, 'plan_id', g.plan_id, 'plan_days', g.plan_days, 'start_date', g.start_date, 'kind', g.kind,
      'today', (t - g.start_date), 'role', m.role,
      'members', (select count(*) from public.together_members x where x.group_id = g.id),
      'done_today', (select count(*) from public.together_progress p where p.group_id = g.id and p.day_index = t - g.start_date),
      'my_done', (select count(*) from public.together_progress p where p.group_id = g.id and p.user_id = uid),
      'open_prayers', (select count(*) from public.prayer_items i where i.group_id = g.id and i.status = 'open'),
      'fasting_now', (select count(*) from public.fast_joins j join public.group_fasts f on f.id = j.fast_id where f.group_id = g.id and j.status = 'fasting')) order by g.created_at desc)
    from public.together_members m join public.together_groups g on g.id = m.group_id where m.user_id = uid), '[]'::jsonb);
end $$;

revoke all on function public._prayer_group(uuid), public._fast_group(uuid) from public, anon, authenticated;
revoke all on function public.prayer_circle_create(text, text, text), public.prayer_circle(uuid), public.prayer_add(uuid, text, text), public.prayer_amen(uuid),
  public.prayer_answer(uuid, text, boolean), public.prayer_remove(uuid), public.fast_create(uuid, text, text, timestamptz, int, text), public.fast_mark(uuid, text),
  public.fast_remove(uuid) from public, anon;
grant execute on function public.prayer_circle_create(text, text, text), public.prayer_circle(uuid), public.prayer_add(uuid, text, text), public.prayer_amen(uuid),
  public.prayer_answer(uuid, text, boolean), public.prayer_remove(uuid), public.fast_create(uuid, text, text, timestamptz, int, text), public.fast_mark(uuid, text),
  public.fast_remove(uuid) to authenticated;
-- ============================================================================
-- SYNC: each Upshifts account's own app data (highlights, notes, journal, plans, settings, Prayer Room (encrypted
-- with the person's PIN before it leaves the device) and more), so every device signed in to the same account shows
-- the same. A person can only ever read and write their own rows. The app merges changes from different devices.
-- Also a shared store of dictionary answers (Merriam-Webster, Wiktionary) that only the server function writes.
-- Additive only.
-- ============================================================================

create table if not exists public.user_sync (
  user_id uuid not null references auth.users (id) on delete cascade,
  doc text not null check (doc ~ '^[A-Za-z0-9_.~-]{1,100}$'),
  body jsonb not null,
  size int not null default 0,
  updated_at timestamptz not null default now(),
  primary key (user_id, doc)
);
alter table public.user_sync enable row level security;
revoke all on public.user_sync from anon, authenticated;

create or replace function public._sync_uid() returns uuid language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return u;
end $$;

create or replace function public.sync_all() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u uuid := public._sync_uid();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('doc', doc, 'body', body)) from public.user_sync where user_id = u), '[]'::jsonb);
end $$;

create or replace function public.sync_get(p_doc text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u uuid := public._sync_uid();
begin
  return (select body from public.user_sync where user_id = u and doc = p_doc);
end $$;

create or replace function public.sync_put(p_doc text, p_body jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public._sync_uid(); sz int := octet_length(p_body::text); total bigint;
begin
  if p_doc !~ '^[A-Za-z0-9_.~-]{1,100}$' then raise exception 'invalid_argument'; end if;
  if sz > 300000 then raise exception 'invalid_argument'; end if;
  select coalesce(sum(size), 0) into total from public.user_sync where user_id = u and doc <> p_doc;
  if total + sz > 60000000 or (select count(*) from public.user_sync where user_id = u) > 3000 then raise exception 'quota_exceeded'; end if;
  insert into public.user_sync (user_id, doc, body, size, updated_at) values (u, p_doc, p_body, sz, now())
    on conflict (user_id, doc) do update set body = excluded.body, size = excluded.size, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.sync_del(p_doc text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public._sync_uid();
begin
  delete from public.user_sync where user_id = u and doc = p_doc;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public._sync_uid(), public.sync_all(), public.sync_get(text), public.sync_put(text, jsonb), public.sync_del(text) from public, anon;
grant execute on function public.sync_all(), public.sync_get(text), public.sync_put(text, jsonb), public.sync_del(text) to authenticated;

-- dictionary answers kept for every reader; only the dict function (service role) reads and writes them
create table if not exists public.dict_cache (
  src text not null check (src in ('mw', 'wk')),
  word text not null check (char_length(word) between 1 and 60),
  body jsonb not null,
  fetched_at timestamptz not null default now(),
  primary key (src, word)
);
alter table public.dict_cache enable row level security;
revoke all on public.dict_cache from anon, authenticated;


-- ============================================================================
-- CIRCLE CHAT: members of a Together group (prayer circles included) talk to each other, WhatsApp style:
-- messages, replies to a message, deleting your own (or, for an admin, anyone's), and what each member has read.
-- Only members can read or write a group's messages; every write goes through the functions below.
-- Additive only: nothing existing is dropped.
-- ============================================================================

create table if not exists public.circle_messages (
  id bigint generated always as identity primary key,
  group_id uuid not null references public.together_groups (id) on delete cascade,
  author uuid not null references auth.users (id) on delete cascade,
  body text not null default '' check (char_length(body) <= 4000),
  reply_to bigint references public.circle_messages (id) on delete set null,
  deleted boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists circle_messages_group on public.circle_messages (group_id, id);
create index if not exists circle_messages_author on public.circle_messages (author, created_at desc);

create table if not exists public.circle_reads (
  group_id uuid not null references public.together_groups (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  last_id bigint not null default 0,
  primary key (group_id, user_id)
);

alter table public.circle_messages enable row level security;
alter table public.circle_reads enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'circle_messages' and policyname = 'members read messages') then
    create policy "members read messages" on public.circle_messages for select to authenticated using (public._together_is_member(group_id)); end if;
end $$;
grant select on public.circle_messages to authenticated;
revoke insert, update, delete, truncate on public.circle_messages, public.circle_reads from anon, authenticated;
revoke select on public.circle_reads from anon, authenticated;
revoke select on public.circle_messages from anon;

-- how a member is named in the chat
create or replace function public._chat_name(p_group uuid, p_user uuid) returns text language sql stable security definer set search_path = public as $$
  select coalesce(nullif(btrim((select display_name from public.profiles where user_id = p_user)), ''),
                  nullif(btrim((select display_name from public.together_members where group_id = p_group and user_id = p_user)), ''), 'A member')
$$;

create or replace function public._chat_row(m public.circle_messages, uid uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', m.id, 'author', m.author, 'name', public._chat_name(m.group_id, m.author),
    'body', case when m.deleted then '' else m.body end, 'deleted', m.deleted, 'mine', m.author = uid, 'at', m.created_at,
    'reply', case when m.reply_to is null then null else (select jsonb_build_object('id', r.id, 'name', public._chat_name(r.group_id, r.author),
      'body', case when r.deleted then '' else left(r.body, 160) end, 'deleted', r.deleted) from public.circle_messages r where r.id = m.reply_to) end)
$$;

-- send a message, optionally as a reply to another message in the same group
create or replace function public.chat_send(p_group uuid, p_body text, p_reply bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); b text := btrim(coalesce(p_body, '')); m public.circle_messages;
begin
  if uid is null then raise exception 'Sign in to chat.'; end if;
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if char_length(b) = 0 then raise exception 'Type a message first.'; end if;
  if char_length(b) > 4000 then raise exception 'That message is too long (4000 letters at most).'; end if;
  if (select count(*) from public.circle_messages where author = uid and created_at > now() - interval '1 minute') >= 30 then raise exception 'You are sending messages very fast. Wait a moment.'; end if;
  if p_reply is not null and not exists (select 1 from public.circle_messages where id = p_reply and group_id = p_group) then p_reply := null; end if;
  insert into public.circle_messages (group_id, author, body, reply_to) values (p_group, uid, b, p_reply) returning * into m;
  insert into public.circle_reads (group_id, user_id, last_id) values (p_group, uid, m.id)
    on conflict (group_id, user_id) do update set last_id = greatest(public.circle_reads.last_id, excluded.last_id);
  return jsonb_build_object('ok', true, 'message', public._chat_row(m, uid));
end $$;

-- the latest messages (p_after = 0), new ones since p_after, or older ones before p_before
create or replace function public.chat_list(p_group uuid, p_after bigint default 0, p_before bigint default null, p_limit int default 60) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); lim int := least(greatest(coalesce(p_limit, 60), 1), 200); rows jsonb; seen bigint;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if p_before is not null then
    select coalesce(jsonb_agg(public._chat_row(x, uid) order by x.id), '[]'::jsonb) into rows from
      (select * from public.circle_messages where group_id = p_group and id < p_before order by id desc limit lim) x;
  elsif coalesce(p_after, 0) > 0 then
    select coalesce(jsonb_agg(public._chat_row(x, uid) order by x.id), '[]'::jsonb) into rows from
      (select * from public.circle_messages where group_id = p_group and id > p_after order by id limit 500) x;
  else
    select coalesce(jsonb_agg(public._chat_row(x, uid) order by x.id), '[]'::jsonb) into rows from
      (select * from public.circle_messages where group_id = p_group order by id desc limit lim) x;
  end if;
  select last_id into seen from public.circle_reads where group_id = p_group and user_id = uid;
  return jsonb_build_object('messages', rows, 'me', uid, 'read', coalesce(seen, 0),
    'more', (p_before is not null or coalesce(p_after, 0) = 0) and exists (select 1 from public.circle_messages where group_id = p_group
      and id < coalesce((select min((e->>'id')::bigint) from jsonb_array_elements(rows) e), 0)));
end $$;

-- deleting leaves "This message was deleted" in its place, as WhatsApp does
create or replace function public.chat_delete(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); m public.circle_messages;
begin
  select * into m from public.circle_messages where id = p_id;
  if not found then return jsonb_build_object('ok', true); end if;
  if not public._together_is_member(m.group_id) or (m.author <> uid and not public._together_is_member(m.group_id, true)) then
    raise exception 'Only the person who sent it, or a group admin, can delete it.'; end if;
  update public.circle_messages set deleted = true, body = '' where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- remember how far a member has read
create or replace function public.chat_read(p_group uuid, p_last bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if not public._together_is_member(p_group) then return jsonb_build_object('ok', false); end if;
  insert into public.circle_reads (group_id, user_id, last_id) values (p_group, uid, coalesce(p_last, 0))
    on conflict (group_id, user_id) do update set last_id = greatest(public.circle_reads.last_id, excluded.last_id);
  return jsonb_build_object('ok', true);
end $$;

-- unread messages in each of my groups: { "<group id>": 3, ... }
create or replace function public.chat_unread() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(m.group_id, n), '{}'::jsonb) from (
    select tm.group_id, (select count(*) from public.circle_messages c where c.group_id = tm.group_id and c.author <> tm.user_id and not c.deleted
      and c.id > coalesce((select last_id from public.circle_reads r where r.group_id = tm.group_id and r.user_id = tm.user_id), 0)) n
    from public.together_members tm where tm.user_id = public._manna_uid()) m where n > 0
$$;

revoke all on function public.chat_send(uuid, text, bigint), public.chat_list(uuid, bigint, bigint, int), public.chat_delete(bigint), public.chat_read(uuid, bigint), public.chat_unread() from public, anon;
grant execute on function public.chat_send(uuid, text, bigint), public.chat_list(uuid, bigint, bigint, int), public.chat_delete(bigint), public.chat_read(uuid, bigint), public.chat_unread() to authenticated;
revoke all on function public._chat_name(uuid, uuid), public._chat_row(public.circle_messages, uuid) from public, anon, authenticated;


-- ============================================================================
-- CIRCLE NOTIFICATIONS: each phone or computer that is signed in gets a private notification key. With it, the device
-- asks "what is new for me?" (also while the app is closed, from the phone's background check) and hears about:
-- chat messages from others, people joining my groups, new prayer requests, answered prayers and new group fasts.
-- The key only reads that summary for its own person; it cannot sign in or change anything else.
-- Additive only: nothing existing is dropped.
-- ============================================================================

create table if not exists public.notify_devices (
  id uuid primary key default gen_random_uuid(),
  secret_hash text not null unique,
  user_id uuid not null references auth.users (id) on delete cascade,
  platform text not null default 'web' check (platform ~ '^[a-z]{2,12}$'),
  prefs jsonb not null default '{"chat": true, "joins": true, "prayers": true}'::jsonb,
  last_msg bigint not null default 0,
  last_poll timestamptz not null default now(),
  last_ask timestamptz not null default now() - interval '1 minute',
  created_at timestamptz not null default now()
);
alter table public.notify_devices add column if not exists last_ask timestamptz not null default now() - interval '1 minute';
create index if not exists notify_devices_user on public.notify_devices (user_id);
alter table public.notify_devices enable row level security;
revoke all on public.notify_devices from anon, authenticated;

create or replace function public._notify_hash(p_secret text) returns text language sql immutable as $$ select encode(sha256(convert_to(coalesce(p_secret, ''), 'UTF8')), 'hex') $$;

-- a signed-in device asks for its key (one person can have up to 20 devices; the oldest goes first)
create or replace function public.notify_register(p_platform text default 'web') returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); sec text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); top bigint;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  select coalesce(max(c.id), 0) into top from public.circle_messages c join public.together_members m on m.group_id = c.group_id and m.user_id = uid;
  insert into public.notify_devices (secret_hash, user_id, platform, last_msg)
    values (public._notify_hash(sec), uid, case when coalesce(p_platform, '') ~ '^[a-z]{2,12}$' then p_platform else 'web' end, top);
  delete from public.notify_devices where user_id = uid and id not in (select id from public.notify_devices where user_id = uid order by created_at desc limit 20);
  return jsonb_build_object('ok', true, 'secret', sec);
end $$;

-- what is new for this device since it last asked
create or replace function public.notify_poll(p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d public.notify_devices; ev jsonb := '[]'::jsonb; top bigint; since timestamptz; now_ts timestamptz := clock_timestamp();
begin
  select * into d from public.notify_devices where secret_hash = public._notify_hash(p_secret);
  if not found then return jsonb_build_object('ok', false, 'gone', true); end if;
  if d.last_ask > now_ts - interval '8 seconds' then return jsonb_build_object('ok', true, 'events', '[]'::jsonb); end if;
  update public.notify_devices set last_ask = now_ts where id = d.id;
  since := d.last_poll;
  select coalesce(max(c.id), d.last_msg) into top from public.circle_messages c join public.together_members m on m.group_id = c.group_id and m.user_id = d.user_id;
  if coalesce((d.prefs->>'chat')::boolean, true) then
    select coalesce(jsonb_agg(x order by (x->>'id')::bigint), '[]'::jsonb) into ev from (
      select jsonb_build_object('kind', 'msg', 'id', c.id, 'group', c.group_id, 'gname', g.name, 'name', public._chat_name(c.group_id, c.author),
        'body', left(c.body, 200), 'at', c.created_at) x
      from public.circle_messages c join public.together_members m on m.group_id = c.group_id and m.user_id = d.user_id join public.together_groups g on g.id = c.group_id
      where c.id > d.last_msg and c.author <> d.user_id and not c.deleted order by c.id limit 60) s;
  end if;
  if coalesce((d.prefs->>'joins')::boolean, true) then
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'join', 'group', j.group_id, 'gname', g.name, 'name', public._chat_name(j.group_id, j.user_id), 'at', j.joined_at) order by j.joined_at)
      from public.together_members j join public.together_members m on m.group_id = j.group_id and m.user_id = d.user_id join public.together_groups g on g.id = j.group_id
      where j.user_id <> d.user_id and j.joined_at > since and j.joined_at <= now_ts), '[]'::jsonb);
  end if;
  if coalesce((d.prefs->>'prayers')::boolean, true) then
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'prayer', 'group', p.group_id, 'gname', g.name, 'name', public._chat_name(p.group_id, p.author), 'title', p.title, 'at', p.created_at) order by p.created_at)
      from public.prayer_items p join public.together_members m on m.group_id = p.group_id and m.user_id = d.user_id join public.together_groups g on g.id = p.group_id
      where p.author <> d.user_id and p.created_at > since and p.created_at <= now_ts), '[]'::jsonb);
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'answered', 'group', p.group_id, 'gname', g.name, 'name', public._chat_name(p.group_id, p.author), 'title', p.title, 'at', p.answered_at) order by p.answered_at)
      from public.prayer_items p join public.together_members m on m.group_id = p.group_id and m.user_id = d.user_id join public.together_groups g on g.id = p.group_id
      where p.author <> d.user_id and p.status = 'answered' and p.answered_at > since and p.answered_at <= now_ts), '[]'::jsonb);
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'fast', 'group', f.group_id, 'gname', g.name, 'name', public._chat_name(f.group_id, f.created_by), 'title', f.title, 'at', f.created_at, 'starts', f.starts_at) order by f.created_at)
      from public.group_fasts f join public.together_members m on m.group_id = f.group_id and m.user_id = d.user_id join public.together_groups g on g.id = f.group_id
      where f.created_by <> d.user_id and f.created_at > since and f.created_at <= now_ts), '[]'::jsonb);
  end if;
  update public.notify_devices set last_msg = greatest(d.last_msg, coalesce(top, 0)), last_poll = now_ts where id = d.id;
  return jsonb_build_object('ok', true, 'events', ev);
end $$;

-- which kinds of notification this device wants
create or replace function public.notify_prefs(p_secret text, p_prefs jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.notify_devices set prefs = jsonb_build_object('chat', coalesce((p_prefs->>'chat')::boolean, true), 'joins', coalesce((p_prefs->>'joins')::boolean, true), 'prayers', coalesce((p_prefs->>'prayers')::boolean, true))
    where secret_hash = public._notify_hash(p_secret); get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

-- signing out on a device ends its notifications
create or replace function public.notify_unregister(p_secret text) returns jsonb
language sql security definer set search_path = public as $$
  with x as (delete from public.notify_devices where secret_hash = public._notify_hash(p_secret) returning 1) select jsonb_build_object('ok', true)
$$;

revoke all on function public.notify_register(text), public.notify_poll(text), public.notify_prefs(text, jsonb), public.notify_unregister(text) from public;
grant execute on function public.notify_register(text) to authenticated;
grant execute on function public.notify_poll(text), public.notify_prefs(text, jsonb), public.notify_unregister(text) to anon, authenticated;

revoke execute on function public.notify_register(text) from anon;
revoke execute on function public._notify_hash(text) from anon, authenticated;
-- ============================================================================
-- APP ERROR REPORTS: when something breaks on a phone or computer, the app sends the error message (no personal
-- data: the message, where in the code, the app version and the kind of device) so it can be found and fixed.
-- Repeats of the same error just raise its count. Additive only.
-- ============================================================================
create table if not exists public.client_errors (
  id bigint generated always as identity primary key,
  msg text not null,
  ver text not null default '',
  platform text not null default '',
  device text not null default '',
  n int not null default 1,
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  unique (msg, ver, platform)
);
alter table public.client_errors enable row level security;
revoke all on public.client_errors from anon, authenticated;

create or replace function public.log_client_error(p_msg text, p_ver text default '', p_platform text default '', p_device text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(btrim(p_msg), '') = '' then return; end if;
  if (select count(*) from public.client_errors where last_at > now() - interval '1 hour') > 3000 then return; end if;
  insert into public.client_errors (msg, ver, platform, device) values (left(p_msg, 1500), left(coalesce(p_ver, ''), 20), left(coalesce(p_platform, ''), 20), left(coalesce(p_device, ''), 200))
    on conflict (msg, ver, platform) do update set n = public.client_errors.n + 1, last_at = now(), device = excluded.device;
end $$;
revoke all on function public.log_client_error(text, text, text, text) from public;
grant execute on function public.log_client_error(text, text, text, text) to anon, authenticated;
-- ============================================================================
-- INSTANT CIRCLE NOTIFICATIONS (Firebase Cloud Messaging). A device stores its push address next to its notification
-- key. When a member does something in a circle, the app asks the "push" edge function to wake the other members'
-- phones; each phone then fetches what is new itself (notify_poll). Pushes carry no message text.
-- Additive only.
-- ============================================================================
alter table public.notify_devices add column if not exists fcm_token text;
create unique index if not exists notify_devices_fcm on public.notify_devices (fcm_token) where fcm_token is not null;
create table if not exists public.push_log (
  user_id uuid not null references auth.users (id) on delete cascade,
  group_id uuid not null references public.together_groups (id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists push_log_user on public.push_log (user_id, at desc);
alter table public.push_log enable row level security;
revoke all on public.push_log from anon, authenticated;

-- a device gives its push address (proved by its own notification key)
create or replace function public.notify_fcm(p_secret text, p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if p_token is null or char_length(p_token) not between 20 and 4096 then return jsonb_build_object('ok', false); end if;
  update public.notify_devices set fcm_token = null where fcm_token = p_token and secret_hash <> public._notify_hash(p_secret);
  update public.notify_devices set fcm_token = p_token where secret_hash = public._notify_hash(p_secret); get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $$;

-- who to wake when the signed-in member did something in a group: the other members' devices that want to hear
-- about it. At most 40 wake-ups a minute per person.
create or replace function public.push_targets(p_group uuid, p_kind text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); pref text := case when p_kind = 'msg' then 'chat' when p_kind = 'join' then 'joins' else 'prayers' end;
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if (select count(*) from public.push_log where user_id = uid and at > now() - interval '1 minute') >= 40 then return '[]'::jsonb; end if;
  insert into public.push_log (user_id, group_id) values (uid, p_group);
  delete from public.push_log where at < now() - interval '1 day';
  return coalesce((select jsonb_agg(d.fcm_token) from public.notify_devices d join public.together_members m on m.user_id = d.user_id and m.group_id = p_group
    where d.user_id <> uid and d.fcm_token is not null and coalesce((d.prefs->>pref)::boolean, true)), '[]'::jsonb);
end $$;

-- push addresses Google says no longer exist (the app was removed): forget them. Only addresses in the caller's groups.
create or replace function public.push_gone(p_tokens text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null then return jsonb_build_object('ok', false); end if;
  update public.notify_devices d set fcm_token = null where d.fcm_token = any(p_tokens)
    and exists (select 1 from public.together_members a join public.together_members b on a.group_id = b.group_id where a.user_id = uid and b.user_id = d.user_id);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.notify_fcm(text, text), public.push_targets(uuid, text), public.push_gone(text[]) from public, anon;
grant execute on function public.notify_fcm(text, text) to anon, authenticated;
grant execute on function public.push_targets(uuid, text), public.push_gone(text[]) to authenticated;
-- ============================================================================
-- FEEDBACK from the app: a problem, an idea or a thank-you, with the app version, device and page attached, and
-- (if the person allows) their recent error reports and a way to reply. Read it in the table "feedback".
-- Additive only.
-- ============================================================================
create table if not exists public.feedback (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  kind text not null default 'problem' check (kind in ('problem', 'idea', 'thanks')),
  body text not null,
  contact text not null default '',
  user_id uuid references auth.users (id) on delete set null,
  ver text not null default '', platform text not null default '', device text not null default '', page text not null default '',
  errors text not null default '',
  done boolean not null default false
);
alter table public.feedback enable row level security;
revoke all on public.feedback from anon, authenticated;

create or replace function public.send_feedback(p_kind text, p_body text, p_contact text default '', p_ver text default '', p_platform text default '',
  p_device text default '', p_page text default '', p_errors text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare b text := btrim(coalesce(p_body, '')); uid uuid;
begin
  uid := auth.uid();
  if char_length(b) < 2 then raise exception 'Write a few words first.'; end if;
  if (select count(*) from public.feedback where at > now() - interval '1 hour') > 300 then raise exception 'Too much feedback right now. Try again later.'; end if;
  if uid is not null and (select count(*) from public.feedback where user_id = uid and at > now() - interval '10 minutes') >= 10 then raise exception 'Thank you! Please wait a few minutes before sending more.'; end if;
  insert into public.feedback (kind, body, contact, user_id, ver, platform, device, page, errors)
  values (case when p_kind in ('problem', 'idea', 'thanks') then p_kind else 'problem' end, left(b, 4000), left(coalesce(p_contact, ''), 200), uid,
          left(coalesce(p_ver, ''), 20), left(coalesce(p_platform, ''), 20), left(coalesce(p_device, ''), 200), left(coalesce(p_page, ''), 60), left(coalesce(p_errors, ''), 4000));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.send_feedback(text, text, text, text, text, text, text, text) from public;
grant execute on function public.send_feedback(text, text, text, text, text, text, text, text) to anon, authenticated;


-- ===== 8.0 Bible Quiz Night and games with friends =====

create table if not exists public.quiz_rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  host uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  questions jsonb not null,
  state text not null default 'lobby' check (state in ('lobby', 'q', 'reveal', 'end')),
  qi int not null default -1,
  q_at timestamptz,
  secs int not null default 20 check (secs between 10 and 60),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.quiz_players (
  room uuid not null references public.quiz_rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 24),
  score int not null default 0,
  joined_at timestamptz not null default now(),
  primary key (room, user_id)
);
create table if not exists public.quiz_answers (
  room uuid not null references public.quiz_rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  qi int not null, choice int not null, ms int not null, points int not null default 0,
  at timestamptz not null default now(),
  primary key (room, user_id, qi)
);
alter table public.quiz_rooms enable row level security;
alter table public.quiz_players enable row level security;
alter table public.quiz_answers enable row level security;
revoke all on public.quiz_rooms, public.quiz_players, public.quiz_answers from anon, authenticated;

create or replace function public._code6() returns text language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 6)
$$;

create or replace function public.quiz_create(p_title text, p_questions jsonb, p_secs int default 20)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c text; rid uuid; q jsonb; n int;
begin
  if uid is null then raise exception 'Sign in to host a quiz.' using errcode = '28000'; end if;
  if jsonb_typeof(p_questions) <> 'array' then raise exception 'No questions.'; end if;
  n := jsonb_array_length(p_questions);
  if n < 3 or n > 40 then raise exception 'A quiz has 3 to 40 questions.'; end if;
  for q in select * from jsonb_array_elements(p_questions) loop
    if coalesce(char_length(q->>'q'), 0) not between 3 and 300 or jsonb_typeof(q->'o') <> 'array' or jsonb_array_length(q->'o') not between 2 and 4
       or (q->>'a') is null or (q->>'a')::int < 0 or (q->>'a')::int >= jsonb_array_length(q->'o') then raise exception 'A question is not complete.'; end if;
  end loop;
  if (select count(*) from public.quiz_rooms where host = uid and created_at > now() - interval '1 day') >= 20 then raise exception 'You have hosted many quizzes today. Try again tomorrow.'; end if;
  delete from public.quiz_rooms where created_at < now() - interval '3 days';
  loop c := public._code6(); exit when not exists (select 1 from public.quiz_rooms where code = c); end loop;
  insert into public.quiz_rooms (code, host, title, questions, secs) values (c, uid, left(trim(p_title), 80), p_questions, greatest(10, least(60, coalesce(p_secs, 20)))) returning id into rid;
  return jsonb_build_object('id', rid, 'code', c);
end $$;

create or replace function public.quiz_join(p_code text, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); r public.quiz_rooms; nm text := left(trim(coalesce(p_name, '')), 24);
begin
  if uid is null then raise exception 'Sign in to join a quiz.' using errcode = '28000'; end if;
  select * into r from public.quiz_rooms where code = upper(trim(p_code));
  if not found then raise exception 'There is no quiz with that code.'; end if;
  if r.state = 'end' then raise exception 'That quiz has finished.'; end if;
  if r.host = uid then return jsonb_build_object('id', r.id, 'host', true); end if;
  if nm = '' then nm := 'Player'; end if;
  if not exists (select 1 from public.quiz_players where room = r.id and user_id = uid) then
    if (select count(*) from public.quiz_players where room = r.id) >= 80 then raise exception 'That quiz is full.'; end if;
    insert into public.quiz_players (room, user_id, name) values (r.id, uid, nm);
  end if;
  return jsonb_build_object('id', r.id, 'host', false);
end $$;

create or replace function public.quiz_state(p_room uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); r public.quiz_rooms; host boolean; q jsonb; open boolean; mine jsonb; dist jsonb; left_ms int;
begin
  select * into r from public.quiz_rooms where id = p_room;
  if not found then raise exception 'There is no quiz here.'; end if;
  host := r.host = uid;
  if not host and not exists (select 1 from public.quiz_players where room = r.id and user_id = uid) then raise exception 'Join the quiz first.'; end if;
  open := r.state in ('reveal', 'end');
  if r.qi >= 0 and r.qi < jsonb_array_length(r.questions) then
    q := r.questions -> r.qi;
    if not open then q := q - 'a'; end if;
  end if;
  left_ms := case when r.state = 'q' then greatest(0, (r.secs * 1000 - extract(epoch from (now() - r.q_at)) * 1000)::int) else null end;
  select jsonb_build_object('choice', choice, 'points', points) into mine from public.quiz_answers where room = r.id and user_id = uid and qi = r.qi;
  if open and r.qi >= 0 then select coalesce(jsonb_object_agg(choice, n), '{}'::jsonb) into dist from (select choice, count(*) n from public.quiz_answers where room = r.id and qi = r.qi group by choice) s; end if;
  return jsonb_build_object('id', r.id, 'code', r.code, 'title', r.title, 'state', r.state, 'qi', r.qi, 'n', jsonb_array_length(r.questions), 'secs', r.secs, 'left', left_ms, 'host', host,
    'q', q, 'mine', mine, 'dist', dist,
    'answered', (select count(*) from public.quiz_answers where room = r.id and qi = r.qi),
    'players', coalesce((select jsonb_agg(jsonb_build_object('name', name, 'score', score, 'me', user_id = uid) order by score desc, joined_at) from public.quiz_players where room = r.id), '[]'::jsonb));
end $$;

create or replace function public.quiz_next(p_room uuid, p_end boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); r public.quiz_rooms;
begin
  select * into r from public.quiz_rooms where id = p_room for update;
  if not found or r.host <> uid then raise exception 'Only the host can move the quiz on.'; end if;
  if p_end or r.state = 'end' then update public.quiz_rooms set state = 'end', updated_at = now() where id = r.id;
  elsif r.state = 'q' then update public.quiz_rooms set state = 'reveal', updated_at = now() where id = r.id;
  elsif r.qi + 1 >= jsonb_array_length(r.questions) then update public.quiz_rooms set state = 'end', updated_at = now() where id = r.id;
  else update public.quiz_rooms set state = 'q', qi = r.qi + 1, q_at = now(), updated_at = now() where id = r.id; end if;
  return public.quiz_state(p_room);
end $$;

create or replace function public.quiz_answer(p_room uuid, p_qi int, p_choice int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); r public.quiz_rooms; ms int; pts int := 0; ok boolean;
begin
  select * into r from public.quiz_rooms where id = p_room;
  if not found or not exists (select 1 from public.quiz_players where room = r.id and user_id = uid) then raise exception 'Join the quiz first.'; end if;
  if r.state <> 'q' or r.qi <> p_qi then raise exception 'This question is closed.'; end if;
  ms := (extract(epoch from (now() - r.q_at)) * 1000)::int;
  if ms > r.secs * 1000 + 1500 then raise exception 'Time is up for this question.'; end if;
  if p_choice < 0 or p_choice >= jsonb_array_length(r.questions -> p_qi -> 'o') then raise exception 'Choose one of the answers.'; end if;
  ok := p_choice = (r.questions -> p_qi ->> 'a')::int;
  if ok then pts := 500 + greatest(0, least(500, round(500 * (1 - ms::numeric / (r.secs * 1000)))::int)); end if;
  insert into public.quiz_answers (room, user_id, qi, choice, ms, points) values (r.id, uid, p_qi, p_choice, ms, pts) on conflict do nothing;
  if found then update public.quiz_players set score = score + pts where room = r.id and user_id = uid;
  else select points into pts from public.quiz_answers where room = r.id and user_id = uid and qi = p_qi; end if;
  return jsonb_build_object('ok', true, 'locked', true);
end $$;

-- ---------- games with friends ----------
create table if not exists public.online_games (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('chess', 'eights')),
  code text unique,
  p0 uuid not null references auth.users(id) on delete cascade,
  p1 uuid references auth.users(id) on delete cascade,
  n0 text not null, n1 text,
  status text not null default 'waiting' check (status in ('waiting', 'active', 'done', 'aborted')),
  turn int not null default 0 check (turn in (0, 1)),
  seq int not null default 0,
  pub jsonb not null default '{}'::jsonb,
  hid jsonb not null default '{}'::jsonb,
  result text, winner int,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists online_games_p0 on public.online_games (p0, updated_at desc);
create index if not exists online_games_p1 on public.online_games (p1, updated_at desc);
alter table public.online_games enable row level security;
revoke all on public.online_games from anon, authenticated;

create or replace function public._og_seat(g public.online_games) returns int language sql stable as $$
  select case when g.p0 = auth.uid() then 0 when g.p1 = auth.uid() then 1 else null end
$$;

create or replace function public._og_view(g public.online_games) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s int := public._og_seat(g);
begin
  return jsonb_build_object('id', g.id, 'kind', g.kind, 'code', case when g.status = 'waiting' then g.code end, 'status', g.status, 'turn', g.turn, 'seq', g.seq, 'seat', s,
    'names', jsonb_build_array(g.n0, g.n1), 'pub', g.pub, 'result', g.result, 'winner', g.winner, 'updated', g.updated_at,
    'hand', case when g.kind = 'eights' and s is not null then coalesce(g.hid -> s::text, '[]'::jsonb) end,
    'counts', case when g.kind = 'eights' then jsonb_build_array(jsonb_array_length(coalesce(g.hid -> '0', '[]')), jsonb_array_length(coalesce(g.hid -> '1', '[]')), jsonb_array_length(coalesce(g.hid -> 'draw', '[]'))) end);
end $$;

create or replace function public.og_create(p_kind text, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c text; g public.online_games;
begin
  if uid is null then raise exception 'Sign in to play with friends.' using errcode = '28000'; end if;
  if p_kind not in ('chess', 'eights') then raise exception 'Unknown game.'; end if;
  if (select count(*) from public.online_games where p0 = uid and created_at > now() - interval '1 day') >= 30 then raise exception 'You have started many games today. Try again tomorrow.'; end if;
  loop c := public._code6(); exit when not exists (select 1 from public.online_games where code = c); end loop;
  insert into public.online_games (kind, code, p0, n0, pub) values (p_kind, c, uid, coalesce(nullif(left(trim(p_name), 24), ''), 'Player'),
    case when p_kind = 'chess' then jsonb_build_object('moves', '[]'::jsonb) else '{}'::jsonb end) returning * into g;
  return public._og_view(g);
end $$;

create or replace function public.og_join(p_code text, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); g public.online_games; deck text[]; top text; i int;
begin
  if uid is null then raise exception 'Sign in to play with friends.' using errcode = '28000'; end if;
  select * into g from public.online_games where code = upper(trim(p_code)) for update;
  if not found then raise exception 'There is no game with that code.'; end if;
  if g.p0 = uid or g.p1 = uid then return public._og_view(g); end if;
  if g.status <> 'waiting' then raise exception 'That game has already started.'; end if;
  g.p1 := uid; g.n1 := coalesce(nullif(left(trim(p_name), 24), ''), 'Player'); g.status := 'active'; g.updated_at := now();
  if g.kind = 'eights' then
    select array_agg(x order by random()) into deck from (select s || r as x from unnest(array['cov', 'kin', 'tem', 'gos']) s, unnest(array['A', '2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K']) r) d;
    i := 15; top := deck[i]; while top like '%8' loop i := i + 1; top := deck[i]; end loop;
    g.hid := jsonb_build_object('0', to_jsonb(deck[1:7]), '1', to_jsonb(deck[8:14]), 'draw', to_jsonb(array_remove(deck[15:52], top)), 'disc', jsonb_build_array(top));
    g.pub := jsonb_build_object('top', top, 'suit', left(top, 3), 'drew', false, 'last', null);
  end if;
  update public.online_games set p1 = g.p1, n1 = g.n1, status = g.status, hid = g.hid, pub = g.pub, updated_at = g.updated_at where id = g.id;
  return public._og_view(g);
end $$;

create or replace function public.og_get(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare g public.online_games;
begin
  select * into g from public.online_games where id = p_id;
  if not found or public._og_seat(g) is null then raise exception 'This game is not yours.'; end if;
  return public._og_view(g);
end $$;

create or replace function public.og_list()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(public._og_view(g) order by g.updated_at desc), '[]'::jsonb)
  from (select * from public.online_games where (p0 = auth.uid() or p1 = auth.uid()) and status <> 'aborted' and updated_at > now() - interval '60 days' order by updated_at desc limit 30) g
$$;

create or replace function public.og_chess(p_id uuid, p_seq int, p_move text, p_result text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g public.online_games; s int;
begin
  select * into g from public.online_games where id = p_id for update;
  if not found then raise exception 'There is no game here.'; end if;
  s := public._og_seat(g);
  if s is null or g.kind <> 'chess' then raise exception 'This game is not yours.'; end if;
  if g.status <> 'active' then raise exception 'This game is not being played.'; end if;
  if g.turn <> s then raise exception 'It is not your turn.'; end if;
  if g.seq <> p_seq then raise exception 'The game moved on. Look again.'; end if;
  if p_move !~ '^[a-h][1-8][a-h][1-8][qrbn]?$' then raise exception 'That is not a move.'; end if;
  g.pub := jsonb_set(g.pub, '{moves}', coalesce(g.pub -> 'moves', '[]'::jsonb) || to_jsonb(p_move));
  update public.online_games set pub = g.pub, seq = seq + 1, turn = 1 - s, updated_at = now(),
    status = case when p_result in ('1-0', '0-1', '1/2') then 'done' else status end,
    result = case when p_result in ('1-0', '0-1', '1/2') then p_result else result end,
    winner = case p_result when '1-0' then 0 when '0-1' then 1 else winner end
  where id = g.id returning * into g;
  return public._og_view(g);
end $$;

create or replace function public.og_eights(p_id uuid, p_seq int, p_action text, p_card text default null, p_suit text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g public.online_games; s int; hand jsonb; top text; card_rank text; draw jsonb; disc jsonb; c text;
begin
  select * into g from public.online_games where id = p_id for update;
  if not found then raise exception 'There is no game here.'; end if;
  s := public._og_seat(g);
  if s is null or g.kind <> 'eights' then raise exception 'This game is not yours.'; end if;
  if g.status <> 'active' then raise exception 'This game is not being played.'; end if;
  if g.turn <> s then raise exception 'It is not your turn.'; end if;
  if g.seq <> p_seq then raise exception 'The game moved on. Look again.'; end if;
  hand := g.hid -> s::text; top := g.pub ->> 'top';
  if p_action = 'play' then
    if not (hand ? p_card) then raise exception 'That card is not in your hand.'; end if;
    card_rank := substr(p_card, 4);
    if card_rank = '8' then
      if p_suit not in ('cov', 'kin', 'tem', 'gos') then raise exception 'Choose a suit for your 8.'; end if;
    elsif left(p_card, 3) <> g.pub ->> 'suit' and card_rank <> substr(top, 4) then raise exception 'That card does not match.'; end if;
    hand := hand - p_card;
    g.hid := jsonb_set(jsonb_set(g.hid, array[s::text], hand), '{disc}', coalesce(g.hid -> 'disc', '[]'::jsonb) || to_jsonb(p_card));
    g.pub := jsonb_build_object('top', p_card, 'suit', case when card_rank = '8' then p_suit else left(p_card, 3) end, 'drew', false, 'last', jsonb_build_object('seat', s, 'act', 'play', 'card', p_card, 'suit', case when card_rank = '8' then p_suit end));
    if jsonb_array_length(hand) = 0 then g.status := 'done'; g.winner := s; g.result := case when s = 0 then '1-0' else '0-1' end; else g.turn := 1 - s; end if;
  elsif p_action = 'draw' then
    if (g.pub ->> 'drew')::boolean then raise exception 'You have drawn already. Play or pass.'; end if;
    draw := coalesce(g.hid -> 'draw', '[]'::jsonb);
    if jsonb_array_length(draw) = 0 then -- shuffle the played cards (all but the top one) back in
      disc := coalesce(g.hid -> 'disc', '[]'::jsonb);
      select coalesce(jsonb_agg(x order by random()), '[]'::jsonb) into draw from jsonb_array_elements_text(disc) x where x <> top;
      g.hid := jsonb_set(g.hid, '{disc}', jsonb_build_array(top));
    end if;
    if jsonb_array_length(draw) = 0 then -- nothing left to draw: the turn passes
      g.pub := g.pub || jsonb_build_object('drew', false, 'last', jsonb_build_object('seat', s, 'act', 'pass')); g.turn := 1 - s;
    else
      c := draw ->> 0; draw := draw - 0;
      g.hid := jsonb_set(jsonb_set(g.hid, '{draw}', draw), array[s::text], hand || to_jsonb(c));
      g.pub := g.pub || jsonb_build_object('drew', true, 'last', jsonb_build_object('seat', s, 'act', 'draw'));
    end if;
  elsif p_action = 'pass' then
    if not coalesce((g.pub ->> 'drew')::boolean, false) then raise exception 'Draw a card before you pass.'; end if;
    g.pub := g.pub || jsonb_build_object('drew', false, 'last', jsonb_build_object('seat', s, 'act', 'pass')); g.turn := 1 - s;
  else raise exception 'Unknown move.'; end if;
  update public.online_games set hid = g.hid, pub = g.pub, turn = g.turn, status = g.status, winner = g.winner, result = g.result, seq = seq + 1, updated_at = now() where id = g.id returning * into g;
  return public._og_view(g);
end $$;

create or replace function public.og_resign(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g public.online_games; s int;
begin
  select * into g from public.online_games where id = p_id for update;
  s := public._og_seat(g);
  if not found or s is null then raise exception 'This game is not yours.'; end if;
  if g.status = 'waiting' and s = 0 then update public.online_games set status = 'aborted', updated_at = now() where id = g.id returning * into g;
  elsif g.status = 'active' then update public.online_games set status = 'done', winner = 1 - s, result = case when s = 0 then '0-1' else '1-0' end, pub = pub || jsonb_build_object('resigned', s), updated_at = now() where id = g.id returning * into g;
  end if;
  return public._og_view(g);
end $$;

revoke all on function public._code6(), public._og_seat(public.online_games), public._og_view(public.online_games) from public, anon, authenticated;
revoke all on function public.quiz_create(text, jsonb, int), public.quiz_join(text, text), public.quiz_state(uuid), public.quiz_next(uuid, boolean), public.quiz_answer(uuid, int, int),
  public.og_create(text, text), public.og_join(text, text), public.og_get(uuid), public.og_list(), public.og_chess(uuid, int, text, text), public.og_eights(uuid, int, text, text, text), public.og_resign(uuid) from public, anon;
grant execute on function public.quiz_create(text, jsonb, int), public.quiz_join(text, text), public.quiz_state(uuid), public.quiz_next(uuid, boolean), public.quiz_answer(uuid, int, int),
  public.og_create(text, text), public.og_join(text, text), public.og_get(uuid), public.og_list(), public.og_chess(uuid, int, text, text), public.og_eights(uuid, int, text, text, text), public.og_resign(uuid) to authenticated;


-- ===== 8.3 "Your move" notifications for games with friends =====
create table if not exists public.og_push_log (user_id uuid not null references auth.users(id) on delete cascade, at timestamptz not null default now());
create index if not exists og_push_log_u on public.og_push_log (user_id, at);
alter table public.og_push_log enable row level security;
revoke all on public.og_push_log from anon, authenticated;

create or replace function public.og_push_targets(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); g public.online_games; s int; other uuid; me text; game text; title text; body text; toks jsonb;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  select * into g from public.online_games where id = p_id;
  if not found then raise exception 'There is no game here.'; end if;
  s := case when g.p0 = uid then 0 when g.p1 = uid then 1 else null end;
  if s is null or g.p1 is null then return jsonb_build_object('tokens', '[]'::jsonb); end if;
  other := case when s = 0 then g.p1 else g.p0 end;
  me := case when s = 0 then g.n0 else g.n1 end;
  game := case when g.kind = 'chess' then 'Biblical Chess' else 'Kingdom Eights' end;
  if g.status = 'active' and g.turn = 1 - s then
    title := 'Your move';
    body := case when g.seq = 0 then me || ' joined your ' || game || ' game.' when g.kind = 'chess' then me || ' moved in ' || game || '.' else me || ' played in ' || game || '.' end;
  elsif g.status = 'done' then
    title := game;
    body := case when (g.pub ->> 'resigned') is not null then me || ' resigned. You won!' when g.winner = 1 - s then 'You won against ' || me || '!' when g.winner = s then me || ' won this game.' else 'The game with ' || me || ' ended in a draw.' end;
  else return jsonb_build_object('tokens', '[]'::jsonb); end if;
  if (select count(*) from public.og_push_log where user_id = uid and at > now() - interval '1 minute') >= 30 then return jsonb_build_object('tokens', '[]'::jsonb); end if;
  insert into public.og_push_log (user_id) values (uid);
  delete from public.og_push_log where at < now() - interval '1 day';
  select coalesce(jsonb_agg(d.fcm_token), '[]'::jsonb) into toks from public.notify_devices d
    where d.user_id = other and d.fcm_token is not null and coalesce((d.prefs->>'games')::boolean, true);
  return jsonb_build_object('tokens', toks, 'title', title, 'body', body);
end $$;
revoke all on function public.og_push_targets(uuid) from public, anon;
grant execute on function public.og_push_targets(uuid) to authenticated;

create or replace function public.notify_prefs(p_secret text, p_prefs jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare n int;
begin
  update public.notify_devices set prefs = jsonb_build_object('chat', coalesce((p_prefs->>'chat')::boolean, true), 'joins', coalesce((p_prefs->>'joins')::boolean, true), 'prayers', coalesce((p_prefs->>'prayers')::boolean, true), 'games', coalesce((p_prefs->>'games')::boolean, true))
    where secret_hash = public._notify_hash(p_secret); get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $function$;


-- ===== 8.4 Guided plans: answers shared in a Together group =====
create table if not exists public.together_answers (
  group_id uuid not null references public.together_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  day_index int not null check (day_index between 0 and 2000),
  q int not null check (q between 0 and 20),
  body text not null check (char_length(body) between 1 and 2000),
  updated_at timestamptz not null default now(),
  primary key (group_id, user_id, day_index, q)
);
alter table public.together_answers enable row level security;
revoke all on public.together_answers from anon, authenticated;

create or replace function public.together_answer(p_group uuid, p_day int, p_q int, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); t text := left(trim(coalesce(p_text, '')), 2000);
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if p_day is null or p_day < 0 or p_day > 2000 or p_q is null or p_q < 0 or p_q > 20 then raise exception 'Bad request.'; end if;
  if t = '' then delete from public.together_answers where group_id = p_group and user_id = uid and day_index = p_day and q = p_q;
  else insert into public.together_answers (group_id, user_id, day_index, q, body) values (p_group, uid, p_day, p_q, t)
    on conflict (group_id, user_id, day_index, q) do update set body = excluded.body, updated_at = now(); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.together_answers(p_group uuid, p_day int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', a.user_id, 'me', a.user_id = uid,
      'name', coalesce(pf.display_name, m.display_name, 'Member'), 'q', a.q, 'body', a.body, 'at', a.updated_at) order by a.q, a.updated_at)
    from public.together_answers a join public.together_members m on m.group_id = a.group_id and m.user_id = a.user_id
    left join public.profiles pf on pf.user_id = a.user_id
    where a.group_id = p_group and a.day_index = p_day), '[]'::jsonb);
end $$;
revoke all on function public.together_answer(uuid, int, int, text), public.together_answers(uuid, int) from public, anon;
grant execute on function public.together_answer(uuid, int, int, text), public.together_answers(uuid, int) to authenticated;


-- ===== 8.5 Reading together in step =====
alter table public.together_groups add column if not exists wait_start boolean not null default false;
alter table public.together_groups add column if not exists lockstep boolean not null default false;

create or replace function public._together_guided_defaults() returns trigger language plpgsql set search_path = public as $$
begin
  if new.plan_id in ('couples-125', 'family-365', 'kids-151', 'teens-180', 'church-365', 'leaders-180') and coalesce(new.kind, 'plan') <> 'prayer' then
    new.wait_start := true; new.lockstep := true;
  end if;
  return new;
end $$;
drop trigger if exists together_guided_defaults on public.together_groups;
create trigger together_guided_defaults before insert on public.together_groups for each row execute function public._together_guided_defaults();

-- Day 1 begins the day the second person joins
create or replace function public._together_start_on_join() returns trigger language plpgsql security definer set search_path = public as $$
declare g public.together_groups;
begin
  select * into g from public.together_groups where id = new.group_id;
  if g.wait_start and (select count(*) from public.together_members where group_id = new.group_id) >= 2 then
    update public.together_groups set start_date = public._together_today(new.user_id), wait_start = false where id = new.group_id;
  end if;
  return new;
end $$;
drop trigger if exists together_start_on_join on public.together_members;
create trigger together_start_on_join after insert on public.together_members for each row execute function public._together_start_on_join();

-- groups already made on a guided plan
update public.together_groups g set lockstep = true,
  wait_start = (select count(*) from public.together_members m where m.group_id = g.id) < 2
  where g.plan_id in ('couples-125', 'family-365', 'kids-151', 'teens-180', 'church-365', 'leaders-180') and coalesce(g.kind, 'plan') <> 'prayer';

create or replace function public.together_state(p_group uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare g public.together_groups;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  select * into g from public.together_groups where id = p_group;
  return jsonb_build_object('wait_start', g.wait_start, 'lockstep', g.lockstep, 'start_date', g.start_date, 'owner', g.owner,
    'members', (select count(*) from public.together_members where group_id = p_group));
end $$;

create or replace function public.together_set_mode(p_group uuid, p_wait boolean, p_lockstep boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public._together_is_member(p_group, true) then raise exception 'Only the group leader can change this.'; end if;
  update public.together_groups set
    wait_start = case when p_wait is null then wait_start when p_wait = false then false
                      else (select count(*) from public.together_members where group_id = p_group) < 2 end,
    start_date = case when p_wait = false and wait_start then public._together_today(public._manna_uid()) else start_date end,
    lockstep = coalesce(p_lockstep, lockstep)
  where id = p_group;
  return public.together_state(p_group);
end $$;

-- who to tell, and the words: the server writes them
create table if not exists public.together_push_log (group_id uuid not null, user_id uuid not null, kind text not null, day_index int not null, at timestamptz not null default now());
create index if not exists together_push_log_i on public.together_push_log (group_id, user_id, kind, at);
alter table public.together_push_log enable row level security;
revoke all on public.together_push_log from anon, authenticated;

create or replace function public.together_push_targets(p_group uuid, p_kind text, p_day int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g public.together_groups; me text; title text; body text; toks jsonb; n int;
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if p_kind not in ('done', 'nudge', 'joined') or p_day is null or p_day < 0 then raise exception 'Bad request.'; end if;
  select * into g from public.together_groups where id = p_group;
  select coalesce(pf.display_name, m.display_name, 'Someone') into me from public.together_members m left join public.profiles pf on pf.user_id = m.user_id where m.group_id = p_group and m.user_id = uid;
  -- limits: one "done" per day index, a reminder at most every 3 hours, one "joined"
  select count(*) into n from public.together_push_log where group_id = p_group and user_id = uid and kind = p_kind and
    ((p_kind = 'done' and day_index = p_day) or (p_kind = 'nudge' and at > now() - interval '3 hours') or p_kind = 'joined');
  if n > 0 then return jsonb_build_object('tokens', '[]'::jsonb, 'limited', true); end if;
  if p_kind = 'done' and not exists (select 1 from public.together_progress where group_id = p_group and user_id = uid and day_index = p_day) then
    return jsonb_build_object('tokens', '[]'::jsonb); end if;
  insert into public.together_push_log (group_id, user_id, kind, day_index) values (p_group, uid, p_kind, p_day);
  delete from public.together_push_log where at < now() - interval '30 days';
  if p_kind = 'joined' then title := g.name; body := me || ' joined. Day 1 starts today!';
  elsif p_kind = 'done' then title := g.name; body := me || ' finished Day ' || (p_day + 1) || '. Your turn 🙏';
  else title := 'Please finish Day ' || (p_day + 1); body := me || ' is waiting for you in ' || g.name || '. Read today’s chapters so you can go on together.'; end if;
  -- everyone else; for done/nudge only those who have not finished that day
  select coalesce(jsonb_agg(d.fcm_token), '[]'::jsonb) into toks from public.notify_devices d
    join public.together_members m on m.user_id = d.user_id and m.group_id = p_group
    where d.user_id <> uid and d.fcm_token is not null and coalesce((d.prefs->>'plans')::boolean, true)
      and (p_kind = 'joined' or not exists (select 1 from public.together_progress p where p.group_id = p_group and p.user_id = d.user_id and p.day_index = p_day));
  return jsonb_build_object('tokens', toks, 'title', title, 'body', body);
end $$;

create or replace function public.notify_prefs(p_secret text, p_prefs jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare n int;
begin
  update public.notify_devices set prefs = jsonb_build_object('chat', coalesce((p_prefs->>'chat')::boolean, true), 'joins', coalesce((p_prefs->>'joins')::boolean, true), 'prayers', coalesce((p_prefs->>'prayers')::boolean, true), 'games', coalesce((p_prefs->>'games')::boolean, true), 'plans', coalesce((p_prefs->>'plans')::boolean, true))
    where secret_hash = public._notify_hash(p_secret); get diagnostics n = row_count;
  return jsonb_build_object('ok', n > 0);
end $function$;

revoke all on function public.together_state(uuid), public.together_set_mode(uuid, boolean, boolean), public.together_push_targets(uuid, text, int) from public, anon;
grant execute on function public.together_state(uuid), public.together_set_mode(uuid, boolean, boolean), public.together_push_targets(uuid, text, int) to authenticated;


-- ===== 8.6 Evening reminders (needs the pg_cron and pg_net extensions) =====
create or replace function public.plan_reminders_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; out jsonb := '[]'::jsonb;
begin
  for r in
    with g as (
      select g.id, g.name, g.plan_days, g.start_date from public.together_groups g
      where g.lockstep and not g.wait_start and coalesce(g.kind, 'plan') <> 'prayer'
    ), m as (
      select g.id gid, g.name, g.plan_days, g.start_date, tm.user_id,
        (select min(s) from generate_series(0, g.plan_days) s where not exists (select 1 from public.together_progress p where p.group_id = g.id and p.user_id = tm.user_id and p.day_index = s)) first_undone,
        coalesce((select tz from public.manna_profiles mp where mp.user_id = tm.user_id), 'Africa/Johannesburg') tz
      from g join public.together_members tm on tm.group_id = g.id
    ), s as (
      select m.*, min(first_undone) over (partition by gid) shared, count(*) over (partition by gid) members from m
    )
    select s.*, d.fcm_token,
      (select string_agg(coalesce(pf.display_name, tm2.display_name, 'Someone'), ', ') from public.together_members tm2 left join public.profiles pf on pf.user_id = tm2.user_id
         where tm2.group_id = s.gid and tm2.user_id <> s.user_id and exists (select 1 from public.together_progress p where p.group_id = s.gid and p.user_id = tm2.user_id and p.day_index = s.shared)) waiting
    from s join public.notify_devices d on d.user_id = s.user_id and d.fcm_token is not null and coalesce((d.prefs->>'plans')::boolean, true)
    where s.members >= 2 and s.shared < s.plan_days and s.first_undone = s.shared
      and s.shared <= ((now() at time zone s.tz)::date - s.start_date)                 -- that day is due
      and extract(hour from (now() at time zone s.tz)) between 19 and 21                -- evening where they are
      and not exists (select 1 from public.together_push_log l where l.group_id = s.gid and l.user_id = s.user_id and l.kind = 'auto' and l.at > now() - interval '20 hours')
  loop
    out := out || jsonb_build_object('token', r.fcm_token, 'group', r.gid, 'user', r.user_id, 'day', r.shared,
      'title', 'Day ' || (r.shared + 1) || ' is waiting',
      'body', case when r.waiting is not null then r.waiting || ' finished Day ' || (r.shared + 1) || ' and ' || case when position(',' in r.waiting) > 0 then 'are' else 'is' end || ' waiting for you in ' || r.name || '.'
                   else r.name || ': read today’s chapters so you can go on together.' end);
  end loop;
  -- one reminder per person per group per evening, however many phones they have
  insert into public.together_push_log (group_id, user_id, kind, day_index)
    select distinct (x->>'group')::uuid, (x->>'user')::uuid, 'auto', (x->>'day')::int from jsonb_array_elements(out) x;
  return out;
end $$;
revoke all on function public.plan_reminders_due() from public, anon, authenticated;
grant execute on function public.plan_reminders_due() to service_role;

create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.unschedule(jobid) from cron.job where jobname = 'plan-evening-reminders';
select cron.schedule('plan-evening-reminders', '*/30 * * * *', $cron$ select net.http_post(url := 'https://tolqqpdhtrmthkprtazh.supabase.co/functions/v1/push', body := '{"cron":"plan-reminders"}'::jsonb, headers := '{"Content-Type":"application/json"}'::jsonb, timeout_milliseconds := 20000); $cron$);
-- 8.6 Couples word challenge: each member's best score in a week's original-language word quiz, seen by the group
create table if not exists public.word_scores (
  group_id uuid not null references public.together_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  week text not null check (week ~ '^\d{4}-W\d{2}$'),
  score int not null check (score between 0 and 100),
  total int not null check (total between 1 and 100),
  updated_at timestamptz not null default now(),
  primary key (group_id, user_id, week)
);
alter table public.word_scores enable row level security;
revoke all on public.word_scores from anon, authenticated;

create or replace function public.word_score_set(p_group uuid, p_week text, p_score int, p_total int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if p_week !~ '^\d{4}-W\d{2}$' or p_total is null or p_total < 1 or p_total > 100 or p_score is null or p_score < 0 or p_score > p_total then raise exception 'Bad request.'; end if;
  insert into public.word_scores (group_id, user_id, week, score, total) values (p_group, uid, p_week, p_score, p_total)
    on conflict (group_id, user_id, week) do update set score = greatest(public.word_scores.score, excluded.score), total = excluded.total, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.word_scores_week(p_group uuid, p_week text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('me', m.user_id = uid, 'name', coalesce(pf.display_name, m.display_name, 'Member'),
      'score', s.score, 'total', s.total) order by s.score desc nulls last)
    from public.together_members m left join public.word_scores s on s.group_id = m.group_id and s.user_id = m.user_id and s.week = p_week
    left join public.profiles pf on pf.user_id = m.user_id
    where m.group_id = p_group), '[]'::jsonb);
end $$;
revoke all on function public.word_score_set(uuid, text, int, int), public.word_scores_week(uuid, text) from public, anon;
grant execute on function public.word_score_set(uuid, text, int, int), public.word_scores_week(uuid, text) to authenticated;
-- 8.7 Shared studies: a member can choose to share their answers to a 5-step passage study with one Together group,
-- so husband and wife (or a small group) can see each other's answers side by side. Sharing is per study and can be undone.
create table if not exists public.study_shares (
  group_id uuid not null references public.together_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  passage text not null check (char_length(passage) between 3 and 60),
  answers jsonb not null default '{}'::jsonb check (octet_length(answers::text) <= 20000),
  updated_at timestamptz not null default now(),
  primary key (group_id, user_id, passage)
);
alter table public.study_shares enable row level security;
revoke all on public.study_shares from anon, authenticated;

create or replace function public.study_share_set(p_group uuid, p_passage text, p_answers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); clean jsonb := '{}'::jsonb; k text; v jsonb;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  if p_passage is null or char_length(p_passage) not between 3 and 60 then raise exception 'Bad request.'; end if;
  if p_answers is null then delete from public.study_shares where group_id = p_group and user_id = uid and passage = p_passage; return jsonb_build_object('ok', true, 'removed', true); end if;
  if jsonb_typeof(p_answers) <> 'object' then raise exception 'Bad request.'; end if;
  for k, v in select * from jsonb_each(p_answers) loop
    if k ~ '^[0-4]\.[0-9]$' and jsonb_typeof(v) = 'string' and char_length(v #>> '{}') between 1 and 3000 then clean := clean || jsonb_build_object(k, v); end if;
  end loop;
  insert into public.study_shares (group_id, user_id, passage, answers) values (p_group, uid, p_passage, clean)
    on conflict (group_id, user_id, passage) do update set answers = excluded.answers, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.study_shares_get(p_group uuid, p_passage text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('me', s.user_id = uid, 'name', coalesce(pf.display_name, m.display_name, 'Member'), 'answers', s.answers, 'at', s.updated_at) order by (s.user_id = uid) desc, s.updated_at)
    from public.study_shares s join public.together_members m on m.group_id = s.group_id and m.user_id = s.user_id
    left join public.profiles pf on pf.user_id = s.user_id
    where s.group_id = p_group and s.passage = p_passage), '[]'::jsonb);
end $$;

create or replace function public.study_shares_list(p_group uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := public._manna_uid();
begin
  if uid is null or not public._together_is_member(p_group) then raise exception 'You are not in this group.'; end if;
  return coalesce((select jsonb_agg(x order by x->>'at' desc) from (
    select jsonb_build_object('passage', s.passage, 'at', max(s.updated_at), 'names', jsonb_agg(case when s.user_id = uid then 'You' else coalesce(pf.display_name, m.display_name, 'Member') end)) x
    from public.study_shares s join public.together_members m on m.group_id = s.group_id and m.user_id = s.user_id
    left join public.profiles pf on pf.user_id = s.user_id
    where s.group_id = p_group group by s.passage order by max(s.updated_at) desc limit 30) q), '[]'::jsonb);
end $$;
revoke all on function public.study_share_set(uuid, text, jsonb), public.study_shares_get(uuid, text), public.study_shares_list(uuid) from public, anon;
grant execute on function public.study_share_set(uuid, text, jsonb), public.study_shares_get(uuid, text), public.study_shares_list(uuid) to authenticated;
-- 8.9 Group fasts: choose how a fast ends (after a set time, on a date, or until God answers) and which days to fast
-- (one continuous fast, every day, or chosen weekdays, each fast day starting at a set time for a set number of hours).
alter table public.group_fasts
  add column if not exists end_mode text not null default 'hours',
  add column if not exists ends_at timestamptz,
  add column if not exists days smallint[],            -- null: one continuous fast; else weekdays fasted (0 = Sunday … 6 = Saturday)
  add column if not exists day_start time,             -- when each fast day begins, in each member's own time
  add column if not exists closed_at timestamptz,      -- ended early, or God answered
  add column if not exists closed_by uuid references auth.users(id) on delete set null,
  add column if not exists answered boolean not null default false,
  add column if not exists answer text;
do $$ begin
  alter table public.group_fasts add constraint group_fasts_end_mode_check check (end_mode in ('hours', 'date', 'answer'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.group_fasts add constraint group_fasts_answer_check check (answer is null or char_length(answer) <= 2000);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.group_fasts add constraint group_fasts_days_check check (days is null or (cardinality(days) between 1 and 7 and days <@ array[0,1,2,3,4,5,6]::smallint[]));
exception when duplicate_object then null; end $$;

create table if not exists public.fast_days (
  fast_id uuid not null references public.group_fasts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null,
  status text not null check (status in ('fasting', 'done')),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  primary key (fast_id, user_id, day)
);
alter table public.fast_days enable row level security;
revoke all on public.fast_days from anon, authenticated;
create table if not exists public.fast_push_log (fast_id uuid not null references public.group_fasts(id) on delete cascade, user_id uuid not null references auth.users(id) on delete cascade, day date not null, primary key (fast_id, user_id, day));
alter table public.fast_push_log enable row level security;
revoke all on public.fast_push_log from anon, authenticated;

-- when a fast ends (null while it is still open)
create or replace function public._fast_end(f public.group_fasts)
returns timestamptz language sql immutable as $$
  select case when f.closed_at is not null then f.closed_at
              when f.end_mode = 'date' then f.ends_at
              when f.end_mode = 'answer' then null
              else f.starts_at + make_interval(hours => f.hours) end
$$;

create or replace function public.fast_plan(p_group uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); id uuid; t text := btrim(coalesce(p->>'title', '')); ty text := coalesce(p->>'type', '');
  st timestamptz; en timestamptz; mode text := coalesce(p->>'end_mode', 'hours'); hrs int; ds smallint[]; dstart time;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  if char_length(t) not between 1 and 80 then raise exception 'Give the fast a name (up to 80 letters).'; end if;
  if ty !~ '^[a-z]{2,12}$' then ty := 'custom'; end if;
  begin st := (p->>'starts')::timestamptz; exception when others then st := null; end;
  if st is null or st < now() - interval '7 days' or st > now() + interval '366 days' then raise exception 'Choose a start within the next year.'; end if;
  if mode not in ('hours', 'date', 'answer') then raise exception 'Choose how the fast ends.'; end if;
  begin hrs := (p->>'hours')::int; exception when others then hrs := null; end;
  if jsonb_typeof(p->'days') = 'array' and jsonb_array_length(p->'days') > 0 then
    select array_agg(distinct x::smallint order by x::smallint) into ds from jsonb_array_elements_text(p->'days') x where x ~ '^[0-6]$';
    if ds is null or cardinality(ds) <> jsonb_array_length(p->'days') then raise exception 'Choose the days to fast.'; end if;
    begin dstart := (p->>'day_start')::time; exception when others then dstart := null; end;
    if dstart is null then raise exception 'Choose what time each fast day begins.'; end if;
    if hrs is null or hrs not between 1 and 24 then raise exception 'Choose how many hours each fast day lasts (1 to 24).'; end if;
    if mode = 'hours' then raise exception 'Choose an end date, or until God answers.'; end if;
  else
    ds := null; dstart := null;
    if mode = 'hours' and (hrs is null or hrs not between 1 and 1000) then raise exception 'Choose how many hours the fast lasts.'; end if;
    if mode <> 'hours' then hrs := coalesce(hrs, 24); hrs := least(greatest(hrs, 1), 1000); end if;
  end if;
  if mode = 'date' then
    begin en := (p->>'ends')::timestamptz; exception when others then en := null; end;
    if en is null or en <= st + interval '1 hour' or en > st + interval '366 days' then raise exception 'Choose an end date after the start, within a year.'; end if;
  end if;
  insert into public.group_fasts (group_id, created_by, title, fast_type, starts_at, hours, focus, end_mode, ends_at, days, day_start)
    values (p_group, uid, t, ty, st, hrs, left(btrim(coalesce(p->>'focus', '')), 400), mode, en, ds, dstart) returning group_fasts.id into id;
  insert into public.fast_joins (fast_id, user_id) values (id, uid);
  return jsonb_build_object('ok', true, 'id', id);
end $$;

-- start, finish, join or leave; for a fast on chosen days, start and finish refer to one day (the member's own date)
create or replace function public.fast_mark(p_fast uuid, p_action text, p_day date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); f public.group_fasts; t date := public._together_today(uid);
begin
  select * into f from public.group_fasts where id = p_fast;
  if not found or not public._together_is_member(f.group_id) then raise exception 'You are not in this circle.'; end if;
  if p_action = 'leave' then delete from public.fast_joins where fast_id = p_fast and user_id = uid; delete from public.fast_days where fast_id = p_fast and user_id = uid and status = 'fasting'; return jsonb_build_object('ok', true); end if;
  insert into public.fast_joins (fast_id, user_id) values (p_fast, uid) on conflict do nothing;
  if f.days is not null and p_action in ('start', 'done') then
    p_day := coalesce(p_day, t);
    if p_day < (f.starts_at - interval '1 day')::date or p_day > t + 1 or p_day < t - 1 then raise exception 'That day is not part of this fast.'; end if;
    if public._fast_end(f) is not null and p_day > (public._fast_end(f) + interval '1 day')::date then raise exception 'This fast has ended.'; end if;
    if p_action = 'start' then
      insert into public.fast_days (fast_id, user_id, day, status) values (p_fast, uid, p_day, 'fasting')
        on conflict (fast_id, user_id, day) do update set status = 'fasting', started_at = now(), ended_at = null;
      update public.fast_joins set status = 'fasting', started_at = now(), ended_at = null where fast_id = p_fast and user_id = uid;
    else
      insert into public.fast_days (fast_id, user_id, day, status, ended_at) values (p_fast, uid, p_day, 'done', now())
        on conflict (fast_id, user_id, day) do update set status = 'done', ended_at = now();
      update public.fast_joins set status = 'joined', ended_at = now() where fast_id = p_fast and user_id = uid and status = 'fasting';
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if p_action = 'start' then update public.fast_joins set status = 'fasting', started_at = now(), ended_at = null where fast_id = p_fast and user_id = uid;
  elsif p_action in ('done', 'finish') then update public.fast_joins set status = 'done', started_at = coalesce(started_at, now()), ended_at = now() where fast_id = p_fast and user_id = uid;
  elsif p_action <> 'join' then raise exception 'Unknown action.'; end if;
  return jsonb_build_object('ok', true);
end $$;
-- the older apps call it without a day
create or replace function public.fast_mark(p_fast uuid, p_action text)
returns jsonb language sql security definer set search_path = public as $$ select public.fast_mark(p_fast, p_action, null::date) $$;

-- end a fast: God answered (with what He did), or it is simply over. The planner or a circle leader can do it, and undo it.
create or replace function public.fast_close(p_fast uuid, p_answered boolean, p_note text, p_undo boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); f public.group_fasts;
begin
  select * into f from public.group_fasts where id = p_fast;
  if not found or not public._together_is_member(f.group_id) then raise exception 'You are not in this circle.'; end if;
  if f.created_by <> uid and not public._together_is_member(f.group_id, true) then raise exception 'Only the person who planned the fast, or a circle leader, can end it.'; end if;
  if p_undo then update public.group_fasts set closed_at = null, closed_by = null, answered = false, answer = null where id = p_fast; return jsonb_build_object('ok', true); end if;
  update public.group_fasts set closed_at = now(), closed_by = uid, answered = coalesce(p_answered, false), answer = nullif(left(btrim(coalesce(p_note, '')), 2000), '') where id = p_fast;
  update public.fast_joins set status = 'done', ended_at = now() where fast_id = p_fast and status = 'fasting';
  update public.fast_days set status = 'done', ended_at = now() where fast_id = p_fast and status = 'fasting';
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.fast_plan(uuid, jsonb), public.fast_mark(uuid, text, date), public.fast_mark(uuid, text), public.fast_close(uuid, boolean, text, boolean) from public, anon;
grant execute on function public.fast_plan(uuid, jsonb), public.fast_mark(uuid, text, date), public.fast_mark(uuid, text), public.fast_close(uuid, boolean, text, boolean) to authenticated;

-- the morning of each fast day (at its start time where each member lives), and when a continuous fast begins
create or replace function public.fast_reminders_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; out jsonb := '[]'::jsonb;
begin
  for r in
    select f.id fid, f.group_id, f.title, f.days, f.hours, j.user_id, d.fcm_token, x.tz, x.lt
    from public.group_fasts f
    join public.fast_joins j on j.fast_id = f.id and j.status <> 'done'
    join public.notify_devices d on d.user_id = j.user_id and d.fcm_token is not null and coalesce((d.prefs->>'prayers')::boolean, true)
    cross join lateral (select coalesce((select tz from public.manna_profiles mp where mp.user_id = j.user_id), 'Africa/Johannesburg') tz) z
    cross join lateral (select z.tz, (now() at time zone z.tz) lt) x
    where f.closed_at is null and (public._fast_end(f) is null or public._fast_end(f) > now())
      and (
        (f.days is not null and x.lt::date >= (f.starts_at at time zone x.tz)::date and extract(dow from x.lt)::smallint = any (f.days)
          and x.lt::time >= f.day_start and x.lt::time < f.day_start + interval '35 minutes')
        or (f.days is null and f.starts_at <= now() and f.starts_at > now() - interval '35 minutes')
      )
      and not exists (select 1 from public.fast_push_log l where l.fast_id = f.id and l.user_id = j.user_id and l.day = x.lt::date)
  loop
    out := out || jsonb_build_object('token', r.fcm_token, 'group', r.group_id, 'user', r.user_id, 'fast', r.fid, 'day', r.lt::date,
      'title', case when r.days is not null then 'Today is a fast day' else 'The fast has begun' end,
      'body', r.title || case when r.days is not null then ': ' || r.hours || ' hours from now. Open the circle to start your fast.' else '. Open the circle to start your fast.' end);
  end loop;
  insert into public.fast_push_log (fast_id, user_id, day)
    select distinct (x->>'fast')::uuid, (x->>'user')::uuid, (x->>'day')::date from jsonb_array_elements(out) x on conflict do nothing;
  return out;
end $$;
revoke all on function public.fast_reminders_due() from public, anon, authenticated;
grant execute on function public.fast_reminders_due() to service_role;
-- 8.9 the circle page gets the new fast details: schedule, end, today's progress, God's answer
create or replace function public.prayer_circle(p_group uuid)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare uid uuid := public._manna_uid(); gr public.together_groups; t date := public._together_today(uid); admin boolean;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  select * into gr from public.together_groups where id = p_group;
  admin := public._together_is_member(p_group, true);
  return jsonb_build_object(
    'group', jsonb_build_object('id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'kind', gr.kind),
    'me', uid, 'admin', admin, 'now', now(), 'today', t,
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(pr.display_name, m.display_name), 'username', pr.username,
        'photo', pr.photo_url, 'role', m.role, 'joined_at', m.joined_at) order by m.role, m.joined_at)
      from public.together_members m left join public.profiles pr on pr.user_id = m.user_id where m.group_id = gr.id), '[]'::jsonb),
    'prayers', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title, 'body', i.body, 'status', i.status, 'answer', i.answer,
        'answered_at', i.answered_at, 'created_at', i.created_at, 'author', i.author,
        'author_name', coalesce((select display_name from public.profiles where user_id = i.author), (select display_name from public.together_members where group_id = gr.id and user_id = i.author), 'A member'),
        'mine', i.author = uid,
        'amens', (select count(*) from public.prayer_amens a where a.item_id = i.id),
        'today', (select count(*) from public.prayer_amens a where a.item_id = i.id and a.day = t),
        'prayed_by', (select count(distinct a.user_id) from public.prayer_amens a where a.item_id = i.id),
        'i_prayed_today', exists (select 1 from public.prayer_amens a where a.item_id = i.id and a.user_id = uid and a.day = t))
      order by (i.status = 'answered'), coalesce(i.answered_at, i.created_at) desc) from public.prayer_items i where i.group_id = gr.id), '[]'::jsonb),
    'fasts', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'title', f.title, 'type', f.fast_type, 'starts_at', f.starts_at, 'hours', f.hours,
        'focus', f.focus, 'created_by', f.created_by, 'mine', f.created_by = uid,
        'end_mode', f.end_mode, 'ends_at', f.ends_at, 'days', f.days, 'day_start', to_char(f.day_start, 'HH24:MI'),
        'closed_at', f.closed_at, 'answered', f.answered, 'answer', f.answer,
        'closed_by_name', case when f.closed_by is null then null else coalesce((select display_name from public.profiles where user_id = f.closed_by), (select display_name from public.together_members where group_id = gr.id and user_id = f.closed_by), 'A member') end,
        'joined', (select count(*) from public.fast_joins j where j.fast_id = f.id),
        'fasting', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'fasting'),
        'done', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'done'),
        'today_done', (select count(*) from public.fast_days x where x.fast_id = f.id and x.day = t and x.status = 'done'),
        'day_count', (select count(*) from public.fast_days x where x.fast_id = f.id and x.status = 'done'),
        'people', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(pr.display_name, m.display_name), 'status', j.status,
              'today', (select x.status from public.fast_days x where x.fast_id = f.id and x.user_id = j.user_id and x.day = t),
              'days', (select count(*) from public.fast_days x where x.fast_id = f.id and x.user_id = j.user_id and x.status = 'done')) order by j.status)
            from public.fast_joins j join public.together_members m on m.group_id = gr.id and m.user_id = j.user_id left join public.profiles pr on pr.user_id = j.user_id where j.fast_id = f.id), '[]'::jsonb),
        'my', (select jsonb_build_object('status', j.status, 'started_at', j.started_at, 'ended_at', j.ended_at,
              'today', (select x.status from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.day = t),
              'today_started', (select x.started_at from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.day = t),
              'days', (select count(*) from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.status = 'done'))
            from public.fast_joins j where j.fast_id = f.id and j.user_id = uid))
      order by (public._fast_end(f) is not null and public._fast_end(f) < now()), f.starts_at desc) from public.group_fasts f
      where f.group_id = gr.id and coalesce(public._fast_end(f), 'infinity'::timestamptz) > now() - interval '60 days'), '[]'::jsonb),
    'invites', case when admin then coalesce((select jsonb_agg(jsonb_build_object('code', v.code, 'uses', v.uses) order by v.created_at desc)
        from public.together_invites v where v.group_id = gr.id and v.revoked_at is null), '[]'::jsonb) else '[]'::jsonb end
  );
end $function$;
-- 8.9 notifications: when God answers a fast, the circle hears it (shown like an answered prayer)
create or replace function public.notify_poll(p_secret text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare d public.notify_devices; ev jsonb := '[]'::jsonb; top bigint; since timestamptz; now_ts timestamptz := clock_timestamp();
begin
  select * into d from public.notify_devices where secret_hash = public._notify_hash(p_secret);
  if not found then return jsonb_build_object('ok', false, 'gone', true); end if;
  if d.last_ask > now_ts - interval '8 seconds' then return jsonb_build_object('ok', true, 'events', '[]'::jsonb); end if;
  update public.notify_devices set last_ask = now_ts where id = d.id;
  since := d.last_poll;
  select coalesce(max(c.id), d.last_msg) into top from public.circle_messages c join public.together_members m on m.group_id = c.group_id and m.user_id = d.user_id;
  if coalesce((d.prefs->>'chat')::boolean, true) then
    select coalesce(jsonb_agg(x order by (x->>'id')::bigint), '[]'::jsonb) into ev from (
      select jsonb_build_object('kind', 'msg', 'id', c.id, 'group', c.group_id, 'gname', g.name, 'name', public._chat_name(c.group_id, c.author),
        'body', left(c.body, 200), 'at', c.created_at) x
      from public.circle_messages c join public.together_members m on m.group_id = c.group_id and m.user_id = d.user_id join public.together_groups g on g.id = c.group_id
      where c.id > d.last_msg and c.author <> d.user_id and not c.deleted order by c.id limit 60) s;
  end if;
  if coalesce((d.prefs->>'joins')::boolean, true) then
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'join', 'group', j.group_id, 'gname', g.name, 'name', public._chat_name(j.group_id, j.user_id), 'at', j.joined_at) order by j.joined_at)
      from public.together_members j join public.together_members m on m.group_id = j.group_id and m.user_id = d.user_id join public.together_groups g on g.id = j.group_id
      where j.user_id <> d.user_id and j.joined_at > since and j.joined_at <= now_ts), '[]'::jsonb);
  end if;
  if coalesce((d.prefs->>'prayers')::boolean, true) then
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'prayer', 'group', p.group_id, 'gname', g.name, 'name', public._chat_name(p.group_id, p.author), 'title', p.title, 'at', p.created_at) order by p.created_at)
      from public.prayer_items p join public.together_members m on m.group_id = p.group_id and m.user_id = d.user_id join public.together_groups g on g.id = p.group_id
      where p.author <> d.user_id and p.created_at > since and p.created_at <= now_ts), '[]'::jsonb);
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'answered', 'group', p.group_id, 'gname', g.name, 'name', public._chat_name(p.group_id, p.author), 'title', p.title, 'at', p.answered_at) order by p.answered_at)
      from public.prayer_items p join public.together_members m on m.group_id = p.group_id and m.user_id = d.user_id join public.together_groups g on g.id = p.group_id
      where p.author <> d.user_id and p.status = 'answered' and p.answered_at > since and p.answered_at <= now_ts), '[]'::jsonb);
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'fast', 'group', f.group_id, 'gname', g.name, 'name', public._chat_name(f.group_id, f.created_by), 'title', f.title, 'at', f.created_at, 'starts', f.starts_at) order by f.created_at)
      from public.group_fasts f join public.together_members m on m.group_id = f.group_id and m.user_id = d.user_id join public.together_groups g on g.id = f.group_id
      where f.created_by <> d.user_id and f.created_at > since and f.created_at <= now_ts), '[]'::jsonb);
    ev := ev || coalesce((select jsonb_agg(jsonb_build_object('kind', 'answered', 'group', f.group_id, 'gname', g.name, 'name', public._chat_name(f.group_id, f.closed_by), 'title', 'the fast “' || f.title || '”', 'at', f.closed_at) order by f.closed_at)
      from public.group_fasts f join public.together_members m on m.group_id = f.group_id and m.user_id = d.user_id join public.together_groups g on g.id = f.group_id
      where f.answered and f.closed_by is distinct from d.user_id and f.closed_at > since and f.closed_at <= now_ts), '[]'::jsonb);
  end if;
  update public.notify_devices set last_msg = greatest(d.last_msg, coalesce(top, 0)), last_poll = now_ts where id = d.id;
  return jsonb_build_object('ok', true, 'events', ev);
end $function$;
-- 8.10 Editing: change a fast after it is planned, give members permission to edit it, comment on it;
-- change the start date of a reading group.
create table if not exists public.fast_editors (
  fast_id uuid not null references public.group_fasts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  added_by uuid references auth.users(id) on delete set null,
  added_at timestamptz not null default now(),
  primary key (fast_id, user_id)
);
alter table public.fast_editors enable row level security;
revoke all on public.fast_editors from anon, authenticated;
create table if not exists public.fast_comments (
  id bigserial primary key,
  fast_id uuid not null references public.group_fasts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists fast_comments_fast on public.fast_comments (fast_id, id);
alter table public.fast_comments enable row level security;
revoke all on public.fast_comments from anon, authenticated;

-- who may change a fast: whoever planned it, a circle leader, or someone they gave permission to
create or replace function public._fast_can_edit(p_fast uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.group_fasts f where f.id = p_fast and public._together_is_member(f.group_id) and (
    f.created_by = auth.uid() or public._together_is_member(f.group_id, true)
    or exists (select 1 from public.fast_editors e where e.fast_id = f.id and e.user_id = auth.uid())))
$$;
-- who may give or take that permission: whoever planned it, or a circle leader
create or replace function public._fast_can_grant(p_fast uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.group_fasts f where f.id = p_fast and (f.created_by = auth.uid() or public._together_is_member(f.group_id, true)))
$$;

create or replace function public.fast_update(p_fast uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); f public.group_fasts; t text := btrim(coalesce(p->>'title', '')); ty text := coalesce(p->>'type', '');
  st timestamptz; en timestamptz; mode text := coalesce(p->>'end_mode', 'hours'); hrs int; ds smallint[]; dstart time;
begin
  select * into f from public.group_fasts where id = p_fast;
  if not found then raise exception 'This fast is no longer here.'; end if;
  if not public._fast_can_edit(p_fast) then raise exception 'Only the person who planned the fast, a circle leader, or someone they chose can change it.'; end if;
  if char_length(t) not between 1 and 80 then raise exception 'Give the fast a name (up to 80 letters).'; end if;
  if ty !~ '^[a-z]{2,12}$' then ty := 'custom'; end if;
  begin st := (p->>'starts')::timestamptz; exception when others then st := null; end;
  if st is null or st < least(f.starts_at, now()) - interval '7 days' or st > now() + interval '366 days' then raise exception 'Choose a start within the next year.'; end if;
  if mode not in ('hours', 'date', 'answer') then raise exception 'Choose how the fast ends.'; end if;
  begin hrs := (p->>'hours')::int; exception when others then hrs := null; end;
  if jsonb_typeof(p->'days') = 'array' and jsonb_array_length(p->'days') > 0 then
    select array_agg(distinct x::smallint order by x::smallint) into ds from jsonb_array_elements_text(p->'days') x where x ~ '^[0-6]$';
    if ds is null or cardinality(ds) <> jsonb_array_length(p->'days') then raise exception 'Choose the days to fast.'; end if;
    begin dstart := (p->>'day_start')::time; exception when others then dstart := null; end;
    if dstart is null then raise exception 'Choose what time each fast day begins.'; end if;
    if hrs is null or hrs not between 1 and 24 then raise exception 'Choose how many hours each fast day lasts (1 to 24).'; end if;
    if mode = 'hours' then raise exception 'Choose an end date, or until God answers.'; end if;
  else
    ds := null; dstart := null;
    if mode = 'hours' and (hrs is null or hrs not between 1 and 1000) then raise exception 'Choose how many hours the fast lasts.'; end if;
    if mode <> 'hours' then hrs := least(greatest(coalesce(hrs, 24), 1), 1000); end if;
  end if;
  if mode = 'date' then
    begin en := (p->>'ends')::timestamptz; exception when others then en := null; end;
    if en is null or en <= st + interval '1 hour' or en > st + interval '366 days' then raise exception 'Choose an end date after the start, within a year.'; end if;
  end if;
  update public.group_fasts set title = t, fast_type = ty, starts_at = st, hours = hrs, focus = left(btrim(coalesce(p->>'focus', '')), 400),
    end_mode = mode, ends_at = en, days = ds, day_start = dstart where id = p_fast;
  -- a new start time means a new reminder
  delete from public.fast_push_log where fast_id = p_fast and day >= current_date;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.fast_editor_set(p_fast uuid, p_user uuid, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid := public._fast_group(p_fast);
begin
  if g is null or not public._fast_can_grant(p_fast) then raise exception 'Only the person who planned the fast, or a circle leader, can choose who edits it.'; end if;
  if not exists (select 1 from public.together_members where group_id = g and user_id = p_user) then raise exception 'That person is not in this circle.'; end if;
  if p_on then insert into public.fast_editors (fast_id, user_id, added_by) values (p_fast, p_user, uid) on conflict do nothing;
  else delete from public.fast_editors where fast_id = p_fast and user_id = p_user; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.fast_comment_add(p_fast uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid := public._fast_group(p_fast); n bigint;
begin
  if g is null or not public._together_is_member(g) then raise exception 'You are not in this circle.'; end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 1000 then raise exception 'Write a comment (up to 1000 letters).'; end if;
  if (select count(*) from public.fast_comments where user_id = uid and created_at > now() - interval '1 minute') >= 10 then raise exception 'Please wait a moment before commenting again.'; end if;
  insert into public.fast_comments (fast_id, user_id, body) values (p_fast, uid, btrim(p_body)) returning id into n;
  return jsonb_build_object('ok', true, 'id', n);
end $$;

create or replace function public.fast_comment_delete(p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); c public.fast_comments;
begin
  select * into c from public.fast_comments where id = p_id;
  if not found then return jsonb_build_object('ok', true); end if;
  if c.user_id <> uid and not public._fast_can_edit(c.fast_id) then raise exception 'You can delete only your own comments.'; end if;
  delete from public.fast_comments where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.fast_comments_get(p_fast uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid := public._manna_uid(); g uuid := public._fast_group(p_fast); can boolean := public._fast_can_edit(p_fast);
begin
  if g is null or not public._together_is_member(g) then raise exception 'You are not in this circle.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'body', c.body, 'at', c.created_at, 'mine', c.user_id = uid, 'can_delete', c.user_id = uid or can,
      'name', coalesce(pr.display_name, m.display_name, 'A member'), 'photo', pr.photo_url) order by c.id)
    from (select * from public.fast_comments where fast_id = p_fast order by id desc limit 200) c
    left join public.together_members m on m.group_id = g and m.user_id = c.user_id left join public.profiles pr on pr.user_id = c.user_id), '[]'::jsonb);
end $$;

-- reading groups: a leader can move the start date (progress is kept by day number)
create or replace function public.together_set_start(p_group uuid, p_start date)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform public._manna_uid();
  if not public._together_is_member(p_group, true) then raise exception 'Only a group admin can change the start date.'; end if;
  if p_start is null or p_start < current_date - 400 or p_start > current_date + 366 then raise exception 'Choose a start date within a year.'; end if;
  update public.together_groups set start_date = p_start, wait_start = false where id = p_group;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.fast_update(uuid, jsonb), public.fast_editor_set(uuid, uuid, boolean), public.fast_comment_add(uuid, text), public.fast_comment_delete(bigint), public.fast_comments_get(uuid), public.together_set_start(uuid, date) from public, anon;
grant execute on function public.fast_update(uuid, jsonb), public.fast_editor_set(uuid, uuid, boolean), public.fast_comment_add(uuid, text), public.fast_comment_delete(bigint), public.fast_comments_get(uuid), public.together_set_start(uuid, date) to authenticated;
-- 8.10 the circle page (also: can_edit, can_grant, editors, comments, user ids) gets the new fast details: schedule, end, today's progress, God's answer
create or replace function public.prayer_circle(p_group uuid)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare uid uuid := public._manna_uid(); gr public.together_groups; t date := public._together_today(uid); admin boolean;
begin
  if not public._together_is_member(p_group) then raise exception 'You are not in this circle.'; end if;
  select * into gr from public.together_groups where id = p_group;
  admin := public._together_is_member(p_group, true);
  return jsonb_build_object(
    'group', jsonb_build_object('id', gr.id, 'name', gr.name, 'description', gr.description, 'cover_url', gr.cover_url, 'kind', gr.kind),
    'me', uid, 'admin', admin, 'now', now(), 'today', t,
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(pr.display_name, m.display_name), 'username', pr.username,
        'photo', pr.photo_url, 'role', m.role, 'joined_at', m.joined_at) order by m.role, m.joined_at)
      from public.together_members m left join public.profiles pr on pr.user_id = m.user_id where m.group_id = gr.id), '[]'::jsonb),
    'prayers', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title, 'body', i.body, 'status', i.status, 'answer', i.answer,
        'answered_at', i.answered_at, 'created_at', i.created_at, 'author', i.author,
        'author_name', coalesce((select display_name from public.profiles where user_id = i.author), (select display_name from public.together_members where group_id = gr.id and user_id = i.author), 'A member'),
        'mine', i.author = uid,
        'amens', (select count(*) from public.prayer_amens a where a.item_id = i.id),
        'today', (select count(*) from public.prayer_amens a where a.item_id = i.id and a.day = t),
        'prayed_by', (select count(distinct a.user_id) from public.prayer_amens a where a.item_id = i.id),
        'i_prayed_today', exists (select 1 from public.prayer_amens a where a.item_id = i.id and a.user_id = uid and a.day = t))
      order by (i.status = 'answered'), coalesce(i.answered_at, i.created_at) desc) from public.prayer_items i where i.group_id = gr.id), '[]'::jsonb),
    'fasts', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'title', f.title, 'type', f.fast_type, 'starts_at', f.starts_at, 'hours', f.hours,
        'focus', f.focus, 'created_by', f.created_by, 'mine', f.created_by = uid,
        'end_mode', f.end_mode, 'ends_at', f.ends_at, 'days', f.days, 'day_start', to_char(f.day_start, 'HH24:MI'),
        'closed_at', f.closed_at, 'answered', f.answered, 'answer', f.answer,
        'can_edit', f.created_by = uid or admin or exists (select 1 from public.fast_editors e where e.fast_id = f.id and e.user_id = uid),
        'can_grant', f.created_by = uid or admin,
        'editors', coalesce((select jsonb_agg(e.user_id) from public.fast_editors e where e.fast_id = f.id), '[]'::jsonb),
        'comments', (select count(*) from public.fast_comments c where c.fast_id = f.id),
        'closed_by_name', case when f.closed_by is null then null else coalesce((select display_name from public.profiles where user_id = f.closed_by), (select display_name from public.together_members where group_id = gr.id and user_id = f.closed_by), 'A member') end,
        'joined', (select count(*) from public.fast_joins j where j.fast_id = f.id),
        'fasting', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'fasting'),
        'done', (select count(*) from public.fast_joins j where j.fast_id = f.id and j.status = 'done'),
        'today_done', (select count(*) from public.fast_days x where x.fast_id = f.id and x.day = t and x.status = 'done'),
        'day_count', (select count(*) from public.fast_days x where x.fast_id = f.id and x.status = 'done'),
        'people', coalesce((select jsonb_agg(jsonb_build_object('user_id', j.user_id, 'name', coalesce(pr.display_name, m.display_name), 'status', j.status,
              'today', (select x.status from public.fast_days x where x.fast_id = f.id and x.user_id = j.user_id and x.day = t),
              'days', (select count(*) from public.fast_days x where x.fast_id = f.id and x.user_id = j.user_id and x.status = 'done')) order by j.status)
            from public.fast_joins j join public.together_members m on m.group_id = gr.id and m.user_id = j.user_id left join public.profiles pr on pr.user_id = j.user_id where j.fast_id = f.id), '[]'::jsonb),
        'my', (select jsonb_build_object('status', j.status, 'started_at', j.started_at, 'ended_at', j.ended_at,
              'today', (select x.status from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.day = t),
              'today_started', (select x.started_at from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.day = t),
              'days', (select count(*) from public.fast_days x where x.fast_id = f.id and x.user_id = uid and x.status = 'done'))
            from public.fast_joins j where j.fast_id = f.id and j.user_id = uid))
      order by (public._fast_end(f) is not null and public._fast_end(f) < now()), f.starts_at desc) from public.group_fasts f
      where f.group_id = gr.id and coalesce(public._fast_end(f), 'infinity'::timestamptz) > now() - interval '60 days'), '[]'::jsonb),
    'invites', case when admin then coalesce((select jsonb_agg(jsonb_build_object('code', v.code, 'uses', v.uses) order by v.created_at desc)
        from public.together_invites v where v.group_id = gr.id and v.revoked_at is null), '[]'::jsonb) else '[]'::jsonb end
  );
end $function$;
