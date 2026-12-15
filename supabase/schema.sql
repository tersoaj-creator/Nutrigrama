-- NutriGrama: banco de dados (cole tudo no SQL Editor do Supabase e clique em Run)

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
