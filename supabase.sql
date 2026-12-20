create extension if not exists vector with schema extensions;

create table if not exists public.documents (
  id bigint generated always as identity primary key,
  content text not null,
  metadata jsonb not null default '{}'::jsonb,
  embedding extensions.vector(256) not null
);
alter table public.documents enable row level security;

create or replace function public.match_documents(
  query_embedding extensions.vector(256),
  query_source text,
  match_count int default 3
)
returns table (content text, metadata jsonb, similarity float)
language sql stable
as $$
  select
    documents.content,
    documents.metadata,
    1 - (documents.embedding <=> query_embedding) as similarity
  from public.documents
  where documents.metadata ->> 'source' = query_source
  order by documents.embedding <=> query_embedding
  limit match_count;
$$;

grant select, insert on public.documents to service_role;
grant usage, select on sequence public.documents_id_seq to service_role;
revoke all on public.documents from anon, authenticated;
revoke all on sequence public.documents_id_seq from anon, authenticated;
revoke all on function public.match_documents(extensions.vector, text, int) from public, anon, authenticated;
grant execute on function public.match_documents(extensions.vector, text, int) to service_role;

drop policy if exists "Workshop PDF uploads" on storage.objects;
create policy "Workshop PDF uploads"
on storage.objects for insert to anon
with check (bucket_id = 'pdfs');
