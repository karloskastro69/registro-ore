-- Registro Ore BeFit: database su Supabase.
-- I dati stanno nello schema "registro", che non è esposto dalle API:
-- la pagina li legge e scrive solo attraverso le funzioni ro_* qui sotto,
-- che controllano il codice di accesso (sessione) e i permessi.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists registro;
revoke all on schema registro from public, anon, authenticated;

create table registro.docs(
  path text primary key,
  coll text not null,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index docs_coll_idx on registro.docs(coll);
create table registro.sessions(
  token text primary key,
  tid text,
  code text not null,
  is_admin boolean not null default false,
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
create table registro.admin(id int primary key default 1 check (id = 1), code text not null);
create table registro.meta(id int primary key default 1 check (id = 1), rev bigint not null default 0);
insert into registro.meta(id, rev) values (1, 0);
create table registro.fails(at timestamptz not null default now());

alter table registro.docs enable row level security;
alter table registro.sessions enable row level security;
alter table registro.admin enable row level security;
alter table registro.meta enable row level security;
alter table registro.fails enable row level security;

create function registro.coll_of(p text) returns text language sql immutable set search_path = '' as
$$ select regexp_replace(p, '/[^/]*$', '') $$;

-- codice attuale di un corsista (null se non esiste)
create function registro.trainer_code(p_tid text) returns text language sql stable security definer set search_path = '' as
$$ select upper(data->'map'->>p_tid) from registro.docs where path = 'secret/codes' $$;

-- sessione valida: se il codice è stato cambiato o il corsista tolto, la sessione non vale più
create function registro.sess(p_token text) returns registro.sessions
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions; ok boolean;
begin
  select * into s from registro.sessions where token = p_token;
  ok := found;
  if ok and not s.is_admin and (
       registro.trainer_code(s.tid) is distinct from s.code
       or not exists (select 1 from registro.docs where path = 'data/staff/trainers/' || s.tid)) then
    ok := false;
  end if;
  if ok and s.is_admin and not exists (select 1 from registro.admin where code = s.code) then
    ok := false;
  end if;
  if not ok then
    delete from registro.sessions where token = p_token;
    raise exception 'not-authenticated' using errcode = '28000';
  end if;
  if s.last_seen < now() - interval '10 minutes' then
    update registro.sessions set last_seen = now() where token = p_token;
  end if;
  return s;
end $$;

create function registro.can_write(s registro.sessions, p_path text, p_new jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if s.is_admin then return true; end if;
  if p_path = 'links/u_' || s.tid or p_path = 'tit/u_' || s.tid then
    return p_new is null or p_new->>'trainerId' = s.tid;
  end if;
  if p_path ~ '^lessons/[^/]+$' then
    select data into old from registro.docs where path = p_path;
    if old is not null and old->>'trainerId' is distinct from s.tid then return false; end if;
    return p_new is null or p_new->>'trainerId' = s.tid;
  end if;
  return false;
end $$;

create function public.ro_login(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c text := upper(trim(coalesce(p_code, ''))); t text; tok text; tname text;
begin
  if (select count(*) from registro.fails where at > now() - interval '10 minutes') > 30 then
    raise exception 'too-many-attempts' using errcode = 'P0001';
  end if;
  if length(c) >= 4 then
    if exists (select 1 from registro.admin where code = c) then
      tok := encode(extensions.gen_random_bytes(24), 'hex');
      insert into registro.sessions(token, tid, code, is_admin) values (tok, null, c, true);
      return jsonb_build_object('token', tok, 'admin', true);
    end if;
    select key into t from registro.docs d, jsonb_each_text(d.data->'map')
      where d.path = 'secret/codes' and upper(value) = c limit 1;
    if t is not null then
      select data->>'name' into tname from registro.docs where path = 'data/staff/trainers/' || t;
      if tname is not null then
        tok := encode(extensions.gen_random_bytes(24), 'hex');
        insert into registro.sessions(token, tid, code, is_admin) values (tok, t, c, false);
        return jsonb_build_object('token', tok, 'admin', false, 'tid', t, 'name', tname);
      end if;
    end if;
  end if;
  insert into registro.fails default values;
  delete from registro.fails where at < now() - interval '1 day';
  return null;
end $$;

create function public.ro_me(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions;
begin
  begin s := registro.sess(p_token); exception when sqlstate '28000' then return null; end;
  return jsonb_build_object('admin', s.is_admin, 'tid', s.tid);
end $$;

create function public.ro_logout(p_token text) returns void
language sql security definer set search_path = '' as $$ delete from registro.sessions where token = p_token $$;

create function public.ro_rev(p_token text) returns bigint
language plpgsql security definer set search_path = '' as $$
begin perform registro.sess(p_token); return (select rev from registro.meta where id = 1); end $$;

create function public.ro_list(p_token text, p_coll text, p_field text default null, p_value text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions := registro.sess(p_token);
begin
  if not s.is_admin and (p_coll = 'secret' or p_coll like 'secret/%') then
    raise exception 'permission-denied' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', regexp_replace(path, '^.*/', ''), 'data', data))
    from registro.docs where coll = p_coll and (p_field is null or data->>p_field = p_value)), '[]'::jsonb);
end $$;

create function public.ro_get(p_token text, p_path text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions := registro.sess(p_token);
begin
  if not s.is_admin and p_path like 'secret/%' then raise exception 'permission-denied' using errcode = '42501'; end if;
  return (select data from registro.docs where path = p_path);
end $$;

create function public.ro_put(p_token text, p_path text, p_data jsonb, p_merge boolean default false) returns void
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions := registro.sess(p_token); newd jsonb;
begin
  if p_path !~ '^[A-Za-z0-9_-]+(/[A-Za-z0-9_.:-]+)+$' then raise exception 'invalid-path' using errcode = '22023'; end if;
  if jsonb_typeof(p_data) <> 'object' then raise exception 'invalid-data' using errcode = '22023'; end if;
  if p_merge then
    select data || p_data into newd from registro.docs where path = p_path;
    if newd is null then raise exception 'not-found' using errcode = 'P0002'; end if;
  else
    newd := p_data;
  end if;
  if not registro.can_write(s, p_path, newd) then raise exception 'permission-denied' using errcode = '42501'; end if;
  insert into registro.docs(path, coll, data, updated_at) values (p_path, registro.coll_of(p_path), newd, now())
    on conflict (path) do update set data = excluded.data, updated_at = now();
  update registro.meta set rev = rev + 1 where id = 1;
end $$;

create function public.ro_del(p_token text, p_path text) returns void
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions := registro.sess(p_token);
begin
  if not registro.can_write(s, p_path, null) then raise exception 'permission-denied' using errcode = '42501'; end if;
  delete from registro.docs where path = p_path;
  update registro.meta set rev = rev + 1 where id = 1;
end $$;

create function public.ro_set_admin_code(p_token text, p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare s registro.sessions := registro.sess(p_token); c text := upper(trim(p_code));
begin
  if not s.is_admin then raise exception 'permission-denied' using errcode = '42501'; end if;
  if c !~ '^[A-Z0-9]{6,12}$' then raise exception 'invalid-code' using errcode = '22023'; end if;
  update registro.admin set code = c where id = 1;
  update registro.sessions set code = c where token = p_token;
  delete from registro.sessions where is_admin and token <> p_token;
end $$;

revoke all on all functions in schema registro from public, anon, authenticated;
revoke all on function public.ro_login(text), public.ro_me(text), public.ro_logout(text), public.ro_rev(text),
  public.ro_list(text, text, text, text), public.ro_get(text, text), public.ro_put(text, text, jsonb, boolean),
  public.ro_del(text, text), public.ro_set_admin_code(text, text) from public;
grant execute on function public.ro_login(text), public.ro_me(text), public.ro_logout(text), public.ro_rev(text),
  public.ro_list(text, text, text, text), public.ro_get(text, text), public.ro_put(text, text, jsonb, boolean),
  public.ro_del(text, text), public.ro_set_admin_code(text, text) to anon, authenticated;
