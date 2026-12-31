-- DietApp: banco de dados (cole tudo no SQL Editor do Supabase e clique em Run)

-- 1) Administradores (Terso e nutricionista responsável). Troque os e-mails abaixo.
create table if not exists public.admins (
  email text primary key,
  nome text
);
insert into public.admins (email, nome) values
  ('EMAIL_DO_TERSO@gmail.com', 'Terso'),
  ('EMAIL_DO_RAFAEL@gmail.com', 'Rafael Serpa')
on conflict (email) do nothing;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where lower(email) = lower(coalesce(auth.jwt() ->> 'email', '')));
$$;

-- 2) Perfil de cada pessoa que entra com Google
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  nome text,
  foto text,
  criado_em timestamptz default now()
);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, nome, foto)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name'), new.raw_user_meta_data->>'avatar_url')
  on conflict (id) do nothing;
  return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 3) Dados de cada cliente (dieta, perfil, medidas, alimentos próprios)
create table if not exists public.user_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  atualizado_em timestamptz default now(),
  atualizado_por text
);

-- 4) Receitas em vídeo (todos leem, só administradores publicam)
create table if not exists public.receitas (
  id uuid primary key default gen_random_uuid(),
  titulo text not null,
  kcal numeric,
  porcoes numeric,
  texto text,
  video_url text,
  video_path text,
  criado_em timestamptz default now()
);

-- Segurança: cada cliente só vê o que é seu; administradores veem tudo
alter table public.admins enable row level security;
alter table public.profiles enable row level security;
alter table public.user_state enable row level security;
alter table public.receitas enable row level security;

drop policy if exists "admins leem admins" on public.admins;
create policy "admins leem admins" on public.admins for select using (public.is_admin());

drop policy if exists "perfil proprio ou admin" on public.profiles;
create policy "perfil proprio ou admin" on public.profiles for select using (id = auth.uid() or public.is_admin());
drop policy if exists "atualiza proprio perfil" on public.profiles;
create policy "atualiza proprio perfil" on public.profiles for update using (id = auth.uid());

drop policy if exists "le dados proprios ou admin" on public.user_state;
create policy "le dados proprios ou admin" on public.user_state for select using (user_id = auth.uid() or public.is_admin());
drop policy if exists "cria dados proprios ou admin" on public.user_state;
create policy "cria dados proprios ou admin" on public.user_state for insert with check (user_id = auth.uid() or public.is_admin());
drop policy if exists "altera dados proprios ou admin" on public.user_state;
create policy "altera dados proprios ou admin" on public.user_state for update using (user_id = auth.uid() or public.is_admin());

drop policy if exists "todos leem receitas" on public.receitas;
create policy "todos leem receitas" on public.receitas for select using (true);
drop policy if exists "admin publica receitas" on public.receitas;
create policy "admin publica receitas" on public.receitas for all using (public.is_admin()) with check (public.is_admin());

-- 5) Pasta de vídeos das receitas (leitura pública, envio só de administradores)
insert into storage.buckets (id, name, public) values ('receitas', 'receitas', true)
on conflict (id) do nothing;
drop policy if exists "admin envia videos" on storage.objects;
create policy "admin envia videos" on storage.objects for insert with check (bucket_id = 'receitas' and public.is_admin());
drop policy if exists "admin apaga videos" on storage.objects;
create policy "admin apaga videos" on storage.objects for delete using (bucket_id = 'receitas' and public.is_admin());

-- 6) Versão para nutricionistas
-- O nutricionista se cadastra com CRN, um administrador aprova, e só então ele cria pacientes.
create table if not exists public.nutricionistas (
  user_id uuid primary key references auth.users(id) on delete cascade,
  nome text not null check (length(nome) between 3 and 80),
  crn text not null check (length(crn) between 2 and 30),
  contato text check (length(contato) <= 80),
  aprovado boolean not null default false,
  prefs jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now()
);

create or replace function public.novo_codigo() returns text
language sql volatile set search_path = '' as $$
  select upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
$$;

create table if not exists public.pacientes (
  id uuid primary key default gen_random_uuid(),
  nutri_id uuid not null references public.nutricionistas(user_id) on delete cascade,
  user_id uuid unique references auth.users(id) on delete set null,
  nome text not null check (length(nome) between 2 and 80),
  email text,
  telefone text,
  rascunho jsonb not null default '{}'::jsonb,
  rascunho_hash text generated always as (md5(rascunho::text)) stored,
  enviado_hash text,
  convite text not null unique default public.novo_codigo(),
  convite_expira timestamptz not null default now() + interval '30 days',
  aceito_em timestamptz,
  retorno date,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create index if not exists pacientes_nutri on public.pacientes (nutri_id);

create table if not exists public.dietas_enviadas (
  id uuid primary key default gen_random_uuid(),
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  nutri_id uuid not null references public.nutricionistas(user_id) on delete cascade,
  data jsonb not null,
  nutri_nome text not null,
  nutri_crn text not null,
  enviada_em timestamptz not null default now(),
  vista_em timestamptz
);
create index if not exists dietas_paciente on public.dietas_enviadas (paciente_id, enviada_em desc);

create or replace function public.nutri_aprovado() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.nutricionistas where user_id = auth.uid() and aprovado);
$$;
create or replace function public.tem_nutri(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.pacientes where user_id = p_user);
$$;

alter table public.nutricionistas enable row level security;
alter table public.pacientes enable row level security;
alter table public.dietas_enviadas enable row level security;

-- Cada um altera só as colunas permitidas; aprovação, convite e envio passam pelas funções abaixo.
revoke all on public.nutricionistas, public.pacientes, public.dietas_enviadas from anon, authenticated;
grant select, insert (user_id, nome, crn, contato), update (contato, prefs) on public.nutricionistas to authenticated;
grant select, delete, insert (nutri_id, nome, email, telefone, rascunho, retorno), update (nome, email, telefone, rascunho, retorno, atualizado_em) on public.pacientes to authenticated;
grant select on public.dietas_enviadas to authenticated;

drop policy if exists "nutri le proprio ou admin" on public.nutricionistas;
create policy "nutri le proprio ou admin" on public.nutricionistas for select using (user_id = auth.uid() or public.is_admin());
drop policy if exists "nutri se cadastra" on public.nutricionistas;
create policy "nutri se cadastra" on public.nutricionistas for insert with check (user_id = auth.uid());
drop policy if exists "nutri altera proprio" on public.nutricionistas;
create policy "nutri altera proprio" on public.nutricionistas for update using (user_id = auth.uid());

-- Nem o administrador vê os pacientes dos nutricionistas.
drop policy if exists "nutri ve seus pacientes" on public.pacientes;
create policy "nutri ve seus pacientes" on public.pacientes for all
  using (nutri_id = auth.uid() and public.nutri_aprovado())
  with check (nutri_id = auth.uid() and public.nutri_aprovado());
drop policy if exists "nutri ve seus envios" on public.dietas_enviadas;
create policy "nutri ve seus envios" on public.dietas_enviadas for select using (nutri_id = auth.uid() and public.nutri_aprovado());

-- Conta de quem é paciente deixa de aparecer para o administrador.
drop policy if exists "perfil proprio ou admin" on public.profiles;
create policy "perfil proprio ou admin" on public.profiles for select using (id = auth.uid() or (public.is_admin() and not public.tem_nutri(id)));
drop policy if exists "le dados proprios ou admin" on public.user_state;
create policy "le dados proprios ou admin" on public.user_state for select using (user_id = auth.uid() or (public.is_admin() and not public.tem_nutri(user_id)));
drop policy if exists "cria dados proprios ou admin" on public.user_state;
create policy "cria dados proprios ou admin" on public.user_state for insert with check (user_id = auth.uid() or (public.is_admin() and not public.tem_nutri(user_id)));
drop policy if exists "altera dados proprios ou admin" on public.user_state;
create policy "altera dados proprios ou admin" on public.user_state for update using (user_id = auth.uid() or (public.is_admin() and not public.tem_nutri(user_id)));

create or replace function public.aprovar_nutri(p_user uuid, p_ok boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'só administradores aprovam'; end if;
  update public.nutricionistas set aprovado = p_ok where user_id = p_user;
end; $$;

create or replace function public.enviar_dieta(p_paciente uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.nutri_aprovado() then raise exception 'cadastro ainda não aprovado'; end if;
  if exists (select 1 from public.pacientes where id = p_paciente and nutri_id = auth.uid() and rascunho ? 'rev') then
    raise exception 'revise e aprove o rascunho antes de enviar';
  end if;
  insert into public.dietas_enviadas (paciente_id, nutri_id, data, nutri_nome, nutri_crn)
    select p.id, p.nutri_id, p.rascunho, n.nome, n.crn
    from public.pacientes p join public.nutricionistas n on n.user_id = p.nutri_id
    where p.id = p_paciente and p.nutri_id = auth.uid()
    returning id into v_id;
  if v_id is null then raise exception 'paciente não encontrado'; end if;
  update public.pacientes set enviado_hash = rascunho_hash where id = p_paciente;
  return v_id;
end; $$;

create or replace function public.novo_convite(p_paciente uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  update public.pacientes set convite = public.novo_codigo(), convite_expira = now() + interval '30 days'
    where id = p_paciente and nutri_id = auth.uid() and user_id is null and public.nutri_aprovado()
    returning convite into v;
  if v is null then raise exception 'paciente não encontrado ou já conectado'; end if;
  return v;
end; $$;

-- O paciente entra com Google, digita o código e autoriza o uso dos dados (data em aceito_em).
create or replace function public.aceitar_convite(p_codigo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'entre com sua conta primeiro'; end if;
  if public.tem_nutri(auth.uid()) then raise exception 'sua conta já está ligada a um nutricionista'; end if;
  update public.pacientes set user_id = auth.uid(), aceito_em = now()
    where convite = upper(p_codigo) and user_id is null and convite_expira > now() and nutri_id <> auth.uid();
  if not found then raise exception 'código não encontrado, já usado ou vencido. Peça outro ao seu nutricionista'; end if;
end; $$;

-- Refeições feitas e peso, marcados pelo paciente a cada dia
create table if not exists public.registros (
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  dia date not null,
  feitas int[] not null default '{}',
  total int not null check (total between 1 and 12),
  peso numeric check (peso between 20 and 400),
  primary key (paciente_id, dia)
);
-- Fotos de evolução: os arquivos ficam na pasta privada "evolucao"
create table if not exists public.fotos (
  id uuid primary key default gen_random_uuid(),
  paciente_id uuid not null references public.pacientes(id) on delete cascade,
  dia date not null,
  vista text not null check (vista in ('frente', 'lado', 'costas')),
  path text not null unique,
  criado_em timestamptz not null default now()
);
create index if not exists fotos_paciente on public.fotos (paciente_id);
alter table public.registros enable row level security;
alter table public.fotos enable row level security;
revoke all on public.registros, public.fotos from anon, authenticated;
grant select on public.registros to authenticated;
grant select, delete, insert (paciente_id, dia, vista, path) on public.fotos to authenticated;

create or replace function public.meu_paciente() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.pacientes where user_id = auth.uid();
$$;
create or replace function public.paciente_do_nutri(p_paciente uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.pacientes where id = p_paciente and nutri_id = auth.uid()) and public.nutri_aprovado();
$$;
create or replace function public.foto_do_nutri(p_path text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fotos f where f.path = p_path and public.paciente_do_nutri(f.paciente_id));
$$;

drop policy if exists "le registros" on public.registros;
create policy "le registros" on public.registros for select using (paciente_id = public.meu_paciente() or public.paciente_do_nutri(paciente_id));
drop policy if exists "le fotos" on public.fotos;
create policy "le fotos" on public.fotos for select using (paciente_id = public.meu_paciente() or public.paciente_do_nutri(paciente_id));
drop policy if exists "paciente envia foto" on public.fotos;
create policy "paciente envia foto" on public.fotos for insert with check (paciente_id = public.meu_paciente() and path like auth.uid()::text || '/%');
drop policy if exists "paciente apaga foto" on public.fotos;
create policy "paciente apaga foto" on public.fotos for delete using (paciente_id = public.meu_paciente());

insert into storage.buckets (id, name, public) values ('evolucao', 'evolucao', false) on conflict (id) do nothing;
drop policy if exists "paciente envia evolucao" on storage.objects;
create policy "paciente envia evolucao" on storage.objects for insert with check (bucket_id = 'evolucao' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "le evolucao" on storage.objects;
create policy "le evolucao" on storage.objects for select using (bucket_id = 'evolucao' and ((storage.foldername(name))[1] = auth.uid()::text or public.foto_do_nutri(name)));
drop policy if exists "apaga evolucao" on storage.objects;
create policy "apaga evolucao" on storage.objects for delete using (bucket_id = 'evolucao' and ((storage.foldername(name))[1] = auth.uid()::text or public.foto_do_nutri(name)));

create or replace function public.registrar_dia(p_dia date, p_feitas int[], p_total int, p_peso numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare v uuid := public.meu_paciente();
begin
  if v is null then raise exception 'você não está ligado a um nutricionista'; end if;
  if p_dia not between current_date - 2 and current_date + 1 then raise exception 'data inválida'; end if;
  insert into public.registros as r (paciente_id, dia, feitas, total, peso) values (v, p_dia, coalesce(p_feitas, '{}'), p_total, p_peso)
    on conflict (paciente_id, dia) do update set feitas = excluded.feitas, total = excluded.total, peso = coalesce(excluded.peso, r.peso);
end; $$;

create or replace function public.minha_dieta() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id,
    'nome', p.nome,
    'registros', (select coalesce(jsonb_agg(jsonb_build_object('dia', r.dia, 'feitas', r.feitas, 'total', r.total, 'peso', r.peso)), '[]'::jsonb) from public.registros r where r.paciente_id = p.id and r.dia > current_date - 60),
    'nutri', jsonb_build_object('nome', coalesce(d.nutri_nome, n.nome), 'crn', coalesce(d.nutri_crn, n.crn), 'contato', n.contato, 'marca', n.prefs->'marca'),
    'dieta', case when d.id is null then null else jsonb_build_object('id', d.id, 'em', d.enviada_em, 'vista', d.vista_em, 'data', d.data) end)
  from public.pacientes p
  join public.nutricionistas n on n.user_id = p.nutri_id
  left join lateral (select * from public.dietas_enviadas x where x.paciente_id = p.id order by x.enviada_em desc limit 1) d on true
  where p.user_id = auth.uid();
$$;

create or replace function public.marcar_vista(p_dieta uuid) returns void
language sql security definer set search_path = '' as $$
  update public.dietas_enviadas d set vista_em = now()
  from public.pacientes p
  where d.id = p_dieta and d.vista_em is null and p.id = d.paciente_id and p.user_id = auth.uid();
$$;

create or replace function public.desvincular() returns void
language sql security definer set search_path = '' as $$
  delete from public.fotos where paciente_id = public.meu_paciente();
  update public.pacientes set user_id = null, aceito_em = null, convite = public.novo_codigo(), convite_expira = now() + interval '30 days'
  where user_id = auth.uid();
$$;

revoke execute on function public.registrar_dia(date, int[], int, numeric) from public, anon;
grant execute on function public.registrar_dia(date, int[], int, numeric) to authenticated;
revoke execute on function public.aprovar_nutri(uuid, boolean), public.enviar_dieta(uuid), public.novo_convite(uuid),
  public.aceitar_convite(text), public.minha_dieta(), public.marcar_vista(uuid), public.desvincular() from public, anon;
grant execute on function public.aprovar_nutri(uuid, boolean), public.enviar_dieta(uuid), public.novo_convite(uuid),
  public.aceitar_convite(text), public.minha_dieta(), public.marcar_vista(uuid), public.desvincular() to authenticated;
