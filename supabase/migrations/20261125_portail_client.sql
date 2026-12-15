-- AutoGarage Pro — Portail client (Module 12).
-- À exécuter après 20261124_documents_imprimes.sql.
-- Principe : AUCUNE table n'est ouverte à « anon ». Le portail appelle uniquement portail_connexion()
-- (security definer) qui vérifie identifiant + code (bcrypt), limite les essais, journalise,
-- et ne renvoie que les données du client authentifié, champs en liste blanche.

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.portail_acces (
  client_id text primary key,
  code_hash text not null,
  actif boolean not null default true,
  cree_le timestamptz not null default now(),
  cree_par uuid,
  derniere_connexion timestamptz
);
create table if not exists public.portail_tentatives (
  ident_hash text primary key,
  essais int not null default 0,
  bloque_jusqua timestamptz,
  maj timestamptz not null default now()
);
create table if not exists public.portail_journal (
  id bigserial primary key,
  at timestamptz not null default now(),
  client_id text,
  evenement text not null,
  ident_hash text
);
create index if not exists portail_journal_at_idx on public.portail_journal (at desc);

alter table public.portail_acces enable row level security;
alter table public.portail_tentatives enable row level security;
alter table public.portail_journal enable row level security;
revoke all on public.portail_acces, public.portail_tentatives, public.portail_journal from public, anon, authenticated;
revoke all on sequence public.portail_journal_id_seq from public, anon, authenticated;
-- Lecture du journal par l'administrateur uniquement.
drop policy if exists portail_journal_select on public.portail_journal;
create policy portail_journal_select on public.portail_journal for select to authenticated using ((select public.app_role()) = 'admin');
grant select on public.portail_journal to authenticated;

-- Définir / renouveler le code d'un client (admin, chef).
create or replace function public.portail_definir_code(p_client_id text, p_code text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if (select public.app_role()) not in ('admin','chef') then raise exception 'Accès refusé'; end if;
  if p_client_id is null or length(p_client_id) = 0 or length(p_client_id) > 64 then raise exception 'Client invalide'; end if;
  if p_code is null or length(p_code) < 8 or length(p_code) > 64 then raise exception 'Code : 8 caractères minimum'; end if;
  if not exists (select 1 from public.clients where id = p_client_id) then raise exception 'Client introuvable'; end if;
  insert into public.portail_acces(client_id, code_hash, actif, cree_par)
  values (p_client_id, crypt(p_code, gen_salt('bf', 10)), true, (select auth.uid()))
  on conflict (client_id) do update set code_hash = excluded.code_hash, actif = true, cree_le = now(), cree_par = excluded.cree_par;
  insert into public.portail_journal(client_id, evenement) values (p_client_id, 'code_defini');
end $$;

create or replace function public.portail_revoquer(p_client_id text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if (select public.app_role()) not in ('admin','chef') then raise exception 'Accès refusé'; end if;
  update public.portail_acces set actif = false where client_id = p_client_id;
  insert into public.portail_journal(client_id, evenement) values (p_client_id, 'acces_revoque');
end $$;

create or replace function public.portail_acces_actifs()
returns table(client_id text, derniere_connexion timestamptz) language sql security definer set search_path = public as $$
  select client_id, derniere_connexion from public.portail_acces
  where actif and (select public.app_role()) in ('admin','chef');
$$;

-- Connexion publique : renvoie {ok:true, ...données} ou {ok:false, erreur}.
create or replace function public.portail_connexion(p_ident text, p_code text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_id text := lower(btrim(coalesce(p_ident, '')));
  v_digits text := regexp_replace(coalesce(p_ident, ''), '\D', '', 'g');
  v_plaque text := regexp_replace(upper(coalesce(p_ident, '')), '[^A-Z0-9]', '', 'g');
  v_ih text;
  v_t public.portail_tentatives%rowtype;
  v_cid text;
  v_c jsonb;
  v_res jsonb;
begin
  if length(v_id) < 4 or length(v_id) > 80 or p_code is null or length(p_code) < 8 or length(p_code) > 64 then
    return jsonb_build_object('ok', false, 'erreur', 'invalide');
  end if;
  v_ih := encode(digest(v_id, 'sha256'), 'hex');
  select * into v_t from public.portail_tentatives where ident_hash = v_ih;
  if found and v_t.bloque_jusqua is not null and v_t.bloque_jusqua > now() then
    insert into public.portail_journal(evenement, ident_hash) values ('bloque', v_ih);
    return jsonb_build_object('ok', false, 'erreur', 'bloque');
  end if;

  select c.id, c.data into v_cid, v_c
  from public.clients c
  join public.portail_acces a on a.client_id = c.id and a.actif
  where a.code_hash = crypt(p_code, a.code_hash)
    and ( lower(coalesce(c.data->>'email','')) = v_id
       or (length(v_digits) >= 8 and (
             right(regexp_replace(coalesce(c.data->>'tel',''),  '\D', '', 'g'), 8) = right(v_digits, 8)
          or right(regexp_replace(coalesce(c.data->>'wa',''),   '\D', '', 'g'), 8) = right(v_digits, 8)))
       or (length(v_plaque) >= 4 and exists (
             select 1 from public.vehicles v
             where v.data->>'client_id' = c.id
               and regexp_replace(upper(coalesce(v.data->>'plaque','')), '[^A-Z0-9]', '', 'g') = v_plaque)) )
  limit 1;

  if v_cid is null then
    insert into public.portail_tentatives(ident_hash, essais, maj) values (v_ih, 1, now())
    on conflict (ident_hash) do update set
      essais = case when public.portail_tentatives.bloque_jusqua is not null and public.portail_tentatives.bloque_jusqua <= now() then 1 else public.portail_tentatives.essais + 1 end,
      bloque_jusqua = case when (case when public.portail_tentatives.bloque_jusqua is not null and public.portail_tentatives.bloque_jusqua <= now() then 1 else public.portail_tentatives.essais + 1 end) >= 5
                           then now() + interval '15 minutes' else null end,
      maj = now();
    insert into public.portail_journal(evenement, ident_hash) values ('echec', v_ih);
    perform pg_sleep(0.4);
    return jsonb_build_object('ok', false, 'erreur', 'identifiants');
  end if;

  delete from public.portail_tentatives where ident_hash = v_ih;
  update public.portail_acces set derniere_connexion = now() where client_id = v_cid;
  insert into public.portail_journal(client_id, evenement, ident_hash) values (v_cid, 'connexion', v_ih);

  v_res := jsonb_build_object(
    'ok', true,
    'client', jsonb_build_object('id', v_cid, 'nom', v_c->>'nom', 'tel', coalesce(v_c->>'tel', v_c->>'wa')),
    'vehicles', coalesce((select jsonb_agg(jsonb_build_object(
        'id', v.id, 'plaque', v.data->>'plaque', 'marque', v.data->>'marque', 'modele', v.data->>'modele',
        'annee', v.data->>'annee', 'km', v.data->'km', 'carbu', v.data->>'carbu', 'couleur', v.data->>'couleur',
        'carnet', v.data->'carnet') order by v.data->>'plaque')
      from public.vehicles v where v.data->>'client_id' = v_cid), '[]'::jsonb),
    'interventions', coalesce((select jsonb_agg(x) from (
        select jsonb_build_object('id', i.id, 'date', i.data->>'date', 'plaque', i.data->>'plaque', 'type', i.data->>'type',
          'statut', i.data->>'statut', 'montant', i.data->'montant', 'description', i.data->>'description',
          'date_remise', i.data->>'date_remise') x
        from public.interventions i where i.data->>'client_id' = v_cid
        order by i.data->>'date' desc limit 100) q), '[]'::jsonb),
    'factures', coalesce((select jsonb_agg(x) from (
        select jsonb_build_object('id', f.id, 'date', f.data->>'date', 'montant', f.data->'montant',
          'statut', f.data->>'statut', 'mode', f.data->>'mode', 'or_id', f.data->>'or_id') x
        from public.factures f where f.data->>'client_id' = v_cid
        order by f.data->>'date' desc limit 100) q), '[]'::jsonb),
    'entretiens', coalesce((select jsonb_agg(x) from (
        select jsonb_build_object('id', e.id, 'plaque', e.data->>'vehicle', 'type', e.data->>'type', 'date', e.data->>'date',
          'km', e.data->'km', 'statut', e.data->>'statut') x
        from public.entretiens e where e.data->>'client_id' = v_cid
        order by e.data->>'date' desc limit 100) q), '[]'::jsonb)
  );
  return v_res;
end $$;

revoke all on function public.portail_definir_code(text, text), public.portail_revoquer(text), public.portail_acces_actifs(), public.portail_connexion(text, text) from public, anon, authenticated;
grant execute on function public.portail_definir_code(text, text), public.portail_revoquer(text), public.portail_acces_actifs() to authenticated;
grant execute on function public.portail_connexion(text, text) to anon, authenticated;
