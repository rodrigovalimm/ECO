-- Eco online: cole tudo no SQL Editor do Supabase e toque em Run. Pode rodar de novo sem perder dados.
create table if not exists public.eco_jogadores (
  id uuid primary key default gen_random_uuid(),
  apelido text not null check (apelido ~ '^[A-Za-z0-9À-ÿ_ ]{3,12}$'),
  segredo text not null unique,
  criado timestamptz not null default now());
create unique index if not exists eco_apelido on public.eco_jogadores (lower(apelido));
create table if not exists public.eco_amizades (
  de uuid not null references public.eco_jogadores on delete cascade,
  para uuid not null references public.eco_jogadores on delete cascade,
  aceita boolean not null default false,
  primary key (de, para), check (de <> para));
create table if not exists public.eco_recordes (
  jogador uuid not null references public.eco_jogadores on delete cascade,
  modo text not null check (modo ~ '^(inf|mut)\.[a-z]{1,10}$'),
  pontos int not null check (pontos between 0 and 1000000),
  primary key (jogador, modo));
create table if not exists public.eco_desafios (
  id bigint generated always as identity primary key,
  de uuid not null references public.eco_jogadores on delete cascade,
  para uuid not null references public.eco_jogadores on delete cascade,
  semente text not null check (semente ~ '^a[a-z0-9]{6,10}$'),
  t int not null check (t between 0 and 36000),
  c int not null check (c between 0 and 15),
  p text not null check (length(p) <= 3400),
  t2 int check (t2 between 0 and 36000),
  c2 int check (c2 between 0 and 15),
  criado timestamptz not null default now());
-- contas com senha e progresso salvo (0.10)
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
alter table public.eco_jogadores add column if not exists senha text,
  add column if not exists erros int not null default 0,
  add column if not exists trava timestamptz,
  add column if not exists progresso text;
create table if not exists public.eco_sessoes (
  segredo text primary key,
  jogador uuid not null references public.eco_jogadores on delete cascade,
  criado timestamptz not null default now());
alter table public.eco_sessoes enable row level security;
revoke all on public.eco_sessoes from anon, authenticated;
-- ninguém lê nem escreve as tabelas direto: só pelas funções abaixo
alter table public.eco_jogadores enable row level security;
alter table public.eco_amizades enable row level security;
alter table public.eco_recordes enable row level security;
alter table public.eco_desafios enable row level security;
revoke all on public.eco_jogadores, public.eco_amizades, public.eco_recordes, public.eco_desafios from anon, authenticated;

create or replace function public.eco_eu(p_token text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; h text := encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
begin
  select id into v from public.eco_jogadores where segredo = h;
  if v is null then select jogador into v from public.eco_sessoes where segredo = h; end if;
  if v is null then raise exception 'sem_conta'; end if;
  return v;
end $$;

create or replace function public.eco_outro(p_apelido text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  select id into v from public.eco_jogadores where lower(apelido) = lower(trim(p_apelido));
  if v is null then raise exception 'nao_achei'; end if;
  return v;
end $$;

create or replace function public.eco_entrar(p_apelido text, p_token text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if length(p_token) < 24 then raise exception 'sem_conta'; end if;
  insert into public.eco_jogadores (apelido, segredo)
  values (trim(p_apelido), encode(sha256(convert_to(p_token, 'UTF8')), 'hex'))
  on conflict (segredo) do update set apelido = excluded.apelido;
exception
  when unique_violation then raise exception 'apelido_usado';
  when check_violation then raise exception 'apelido_ruim';
end $$;

create or replace function public.eco_pedir(p_token text, p_apelido text) returns text
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token); ele uuid := public.eco_outro(p_apelido);
begin
  if eu = ele then raise exception 'voce_mesmo'; end if;
  update public.eco_amizades set aceita = true where de = ele and para = eu;
  if found then return 'amigos'; end if;
  if (select count(*) from public.eco_amizades where de = eu) >= 50 then raise exception 'limite'; end if;
  insert into public.eco_amizades (de, para) values (eu, ele) on conflict do nothing;
  return 'pedido';
end $$;

create or replace function public.eco_remover(p_token text, p_apelido text) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token); ele uuid := public.eco_outro(p_apelido);
begin
  delete from public.eco_amizades where (de = eu and para = ele) or (de = ele and para = eu);
  delete from public.eco_desafios where (de = eu and para = ele) or (de = ele and para = eu);
end $$;

create or replace function public.eco_recorde(p_token text, p_recordes jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  insert into public.eco_recordes (jogador, modo, pontos)
  select eu, key, value::int from jsonb_each_text(p_recordes) limit 12
  on conflict (jogador, modo) do update set pontos = greatest(public.eco_recordes.pontos, excluded.pontos);
end $$;

create or replace function public.eco_desafiar(p_token text, p_apelido text, p_semente text, p_t int, p_c int, p_p text) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token); ele uuid := public.eco_outro(p_apelido);
begin
  if not exists (select 1 from public.eco_amizades where aceita and ((de = eu and para = ele) or (de = ele and para = eu))) then
    raise exception 'nao_amigo'; end if;
  if exists (select 1 from public.eco_desafios where de = eu and para = ele and t2 is null) then raise exception 'ja_tem'; end if;
  insert into public.eco_desafios (de, para, semente, t, c, p) values (eu, ele, p_semente, p_t, p_c, p_p);
  delete from public.eco_desafios where id in (
    select id from public.eco_desafios where de = eu and para = ele and t2 is not null order by id desc offset 30);
end $$;

create or replace function public.eco_responder(p_token text, p_id bigint, p_t int, p_c int) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  update public.eco_desafios set t2 = p_t, c2 = p_c where id = p_id and para = eu and t2 is null;
end $$;

create or replace function public.eco_painel(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  return jsonb_build_object(
    'apelido', (select apelido from public.eco_jogadores where id = eu),
    'pedidos', coalesce((select jsonb_agg(j.apelido order by j.apelido) from public.eco_amizades a
        join public.eco_jogadores j on j.id = a.de where a.para = eu and not a.aceita), '[]'),
    'enviados', coalesce((select jsonb_agg(j.apelido order by j.apelido) from public.eco_amizades a
        join public.eco_jogadores j on j.id = a.para where a.de = eu and not a.aceita), '[]'),
    'gente', (select jsonb_agg(jsonb_build_object(
        'apelido', j.apelido, 'eu', j.id = eu,
        'recordes', coalesce((select jsonb_object_agg(r.modo, r.pontos) from public.eco_recordes r where r.jogador = j.id), '{}'),
        'aguardando', exists (select 1 from public.eco_desafios d where d.de = eu and d.para = j.id and d.t2 is null),
        'placar', (select jsonb_build_object(
            'v', count(*) filter (where x.meu > x.dele), 'd', count(*) filter (where x.meu < x.dele), 'e', count(*) filter (where x.meu = x.dele))
          from (select
              case when d.de = eu then (case when d.c >= 15 then 100000 - d.t else d.c end) else (case when d.c2 >= 15 then 100000 - d.t2 else d.c2 end) end as meu,
              case when d.de = eu then (case when d.c2 >= 15 then 100000 - d.t2 else d.c2 end) else (case when d.c >= 15 then 100000 - d.t else d.c end) end as dele
            from public.eco_desafios d where d.t2 is not null and ((d.de = eu and d.para = j.id) or (d.de = j.id and d.para = eu))) x)))
      from public.eco_jogadores j
      where j.id = eu or exists (select 1 from public.eco_amizades a where a.aceita and ((a.de = eu and a.para = j.id) or (a.de = j.id and a.para = eu)))),
    'desafios', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'de', j.apelido, 'semente', d.semente, 't', d.t, 'c', d.c, 'p', d.p) order by d.id)
        from public.eco_desafios d join public.eco_jogadores j on j.id = d.de where d.para = eu and d.t2 is null), '[]'));
end $$;

create or replace function public.eco_criar(p_apelido text, p_senha text, p_token text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if length(p_token) < 24 then raise exception 'sem_conta'; end if;
  if length(p_senha) not between 6 and 60 then raise exception 'senha_curta'; end if;
  insert into public.eco_jogadores (apelido, segredo, senha)
  values (trim(p_apelido), encode(sha256(convert_to(p_token, 'UTF8')), 'hex'), extensions.crypt(p_senha, extensions.gen_salt('bf', 10)));
exception
  when unique_violation then raise exception 'apelido_usado';
  when check_violation then raise exception 'apelido_ruim';
end $$;

-- devolve o erro em vez de lançar, para a contagem de tentativas não ser desfeita
create or replace function public.eco_login(p_apelido text, p_senha text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare j public.eco_jogadores;
begin
  if length(p_token) < 24 then raise exception 'sem_conta'; end if;
  select * into j from public.eco_jogadores where lower(apelido) = lower(trim(p_apelido)) for update;
  if j.id is null or j.senha is null then return jsonb_build_object('erro', 'login_errado'); end if;
  if j.trava > now() then return jsonb_build_object('erro', 'travado'); end if;
  if extensions.crypt(p_senha, j.senha) <> j.senha then
    update public.eco_jogadores set erros = case when erros >= 4 then 0 else erros + 1 end,
      trava = case when erros >= 4 then now() + interval '15 minutes' else trava end where id = j.id;
    return jsonb_build_object('erro', 'login_errado');
  end if;
  update public.eco_jogadores set erros = 0, trava = null where id = j.id;
  insert into public.eco_sessoes (segredo, jogador) values (encode(sha256(convert_to(p_token, 'UTF8')), 'hex'), j.id) on conflict do nothing;
  delete from public.eco_sessoes where segredo in (select segredo from public.eco_sessoes where jogador = j.id order by criado desc offset 5);
  return jsonb_build_object('apelido', j.apelido);
end $$;

-- só para conta antiga, criada sem senha
create or replace function public.eco_senha(p_token text, p_senha text) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  if length(p_senha) not between 6 and 60 then raise exception 'senha_curta'; end if;
  update public.eco_jogadores set senha = extensions.crypt(p_senha, extensions.gen_salt('bf', 10)) where id = eu and senha is null;
end $$;

create or replace function public.eco_apelido(p_token text, p_apelido text) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  update public.eco_jogadores set apelido = trim(p_apelido) where id = eu;
exception
  when unique_violation then raise exception 'apelido_usado';
  when check_violation then raise exception 'apelido_ruim';
end $$;

-- cria a senha (conta antiga) ou troca, conferindo a atual
create or replace function public.eco_trocar_senha(p_token text, p_atual text, p_nova text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token); j public.eco_jogadores;
begin
  if length(p_nova) not between 6 and 60 then return jsonb_build_object('erro', 'senha_curta'); end if;
  select * into j from public.eco_jogadores where id = eu for update;
  if j.senha is not null then
    if j.trava > now() then return jsonb_build_object('erro', 'travado'); end if;
    if extensions.crypt(p_atual, j.senha) <> j.senha then
      update public.eco_jogadores set erros = case when erros >= 4 then 0 else erros + 1 end,
        trava = case when erros >= 4 then now() + interval '15 minutes' else trava end where id = eu;
      return jsonb_build_object('erro', 'atual_errada');
    end if;
  end if;
  update public.eco_jogadores set senha = extensions.crypt(p_nova, extensions.gen_salt('bf', 10)), erros = 0, trava = null where id = eu;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.eco_carregar(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  return (select jsonb_build_object('apelido', apelido, 'senha', senha is not null, 'progresso', progresso) from public.eco_jogadores where id = eu);
end $$;

create or replace function public.eco_salvar(p_token text, p_progresso text) returns void
language plpgsql security definer set search_path = '' as $$
declare eu uuid := public.eco_eu(p_token);
begin
  if length(p_progresso) > 8000 then return; end if;
  update public.eco_jogadores set progresso = p_progresso where id = eu;
end $$;

create or replace function public.eco_sair(p_token text) returns void
language plpgsql security definer set search_path = '' as $$
declare h text := encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
begin
  delete from public.eco_sessoes where segredo = h;
  update public.eco_jogadores set segredo = encode(sha256(convert_to(gen_random_uuid()::text, 'UTF8')), 'hex') where segredo = h and senha is not null;
end $$;

grant execute on function public.eco_criar(text, text, text), public.eco_login(text, text, text), public.eco_senha(text, text),
  public.eco_apelido(text, text), public.eco_trocar_senha(text, text, text),
  public.eco_carregar(text), public.eco_salvar(text, text), public.eco_sair(text) to anon;
revoke execute on function public.eco_eu(text), public.eco_outro(text) from public, anon, authenticated;
grant execute on function public.eco_entrar(text, text), public.eco_pedir(text, text), public.eco_remover(text, text),
  public.eco_recorde(text, jsonb), public.eco_desafiar(text, text, text, int, int, text),
  public.eco_responder(text, bigint, int, int), public.eco_painel(text) to anon;
