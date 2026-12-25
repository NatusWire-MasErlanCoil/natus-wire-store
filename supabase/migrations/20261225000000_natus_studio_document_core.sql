-- NATUS Studio document core
-- Applied to Supabase project fbsluxcydptlvkizuanl on 2026-12-25.
-- Keeps the existing section CMS intact while introducing versioned page documents.

create table if not exists public.natus_pages (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null default 'Halaman baru',
  is_homepage boolean not null default false,
  is_published boolean not null default false,
  published_revision_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint natus_pages_slug_format check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$')
);
create unique index if not exists natus_pages_one_homepage_idx on public.natus_pages (is_homepage) where is_homepage;

create table if not exists public.natus_page_drafts (
  id uuid primary key default gen_random_uuid(),
  page_id uuid not null unique references public.natus_pages(id) on delete cascade,
  schema_version integer not null default 1 check (schema_version > 0),
  document_json jsonb not null default '{"schemaVersion":1,"nodes":[]}'::jsonb,
  revision integer not null default 1 check (revision > 0),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now(),
  constraint natus_draft_document_schema check (jsonb_typeof(document_json) = 'object' and document_json ? 'schemaVersion' and document_json ? 'nodes' and jsonb_typeof(document_json->'nodes') = 'array')
);

create table if not exists public.natus_page_publications (
  id uuid primary key default gen_random_uuid(),
  page_id uuid not null references public.natus_pages(id) on delete cascade,
  schema_version integer not null check (schema_version > 0),
  document_json jsonb not null,
  revision integer not null check (revision > 0),
  published_by uuid references auth.users(id) on delete set null,
  published_at timestamptz not null default now(),
  constraint natus_publication_document_schema check (jsonb_typeof(document_json) = 'object' and document_json ? 'schemaVersion' and document_json ? 'nodes' and jsonb_typeof(document_json->'nodes') = 'array'),
  unique(page_id, revision)
);

alter table public.natus_pages enable row level security;
alter table public.natus_page_drafts enable row level security;
alter table public.natus_page_publications enable row level security;

drop policy if exists "NATUS pages owner all" on public.natus_pages;
create policy "NATUS pages owner all" on public.natus_pages for all to authenticated using (public.is_natus_owner()) with check (public.is_natus_owner());
drop policy if exists "NATUS pages public published read" on public.natus_pages;
create policy "NATUS pages public published read" on public.natus_pages for select to anon, authenticated using (is_published = true);
drop policy if exists "NATUS drafts owner all" on public.natus_page_drafts;
create policy "NATUS drafts owner all" on public.natus_page_drafts for all to authenticated using (public.is_natus_owner()) with check (public.is_natus_owner());
drop policy if exists "NATUS publications owner all" on public.natus_page_publications;
create policy "NATUS publications owner all" on public.natus_page_publications for all to authenticated using (public.is_natus_owner()) with check (public.is_natus_owner());
drop policy if exists "NATUS publications public current read" on public.natus_page_publications;
create policy "NATUS publications public current read" on public.natus_page_publications for select to anon, authenticated using (exists (select 1 from public.natus_pages p where p.id = page_id and p.is_published = true and p.published_revision_id = id));

grant select on public.natus_pages to anon, authenticated;
grant select, insert, update, delete on public.natus_pages to authenticated;
grant select on public.natus_page_publications to anon, authenticated;
grant insert, update, delete, select on public.natus_page_publications to authenticated;
grant select, insert, update, delete on public.natus_page_drafts to authenticated;

with page as (
  insert into public.natus_pages (slug, title, is_homepage, is_published)
  values ('home', 'Beranda', true, false)
  on conflict (slug) do update set title = excluded.title
  returning id
),
doc as (
  select jsonb_build_object('schemaVersion', 1, 'page', jsonb_build_object('slug','home','title','Beranda'),
    'nodes', coalesce((select jsonb_agg(jsonb_build_object('id', id::text, 'type', section_type, 'key', section_key, 'label', label, 'enabled', enabled, 'sortOrder', sort_order, 'props', config) order by sort_order) from public.natus_page_sections), '[]'::jsonb)
  ) as document_json
)
insert into public.natus_page_drafts (page_id, schema_version, document_json, revision)
select page.id, 1, doc.document_json, 1 from page cross join doc
on conflict (page_id) do nothing;

comment on table public.natus_pages is 'NATUS Studio page registry and published revision pointer.';
comment on table public.natus_page_drafts is 'Private editable NATUS Studio documents; separate from published snapshots.';
comment on table public.natus_page_publications is 'Immutable NATUS Studio publication snapshots; public can read only the active snapshot.';
