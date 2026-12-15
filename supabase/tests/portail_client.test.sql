-- Test du portail client. Usage (migrations 20261121 à 20261125) : psql -f supabase/tests/portail_client.test.sql
\set ON_ERROR_STOP off
begin;
create temp table res(name text, ok boolean, detail text);
grant all on res to public;
insert into auth.users(id,email) values ('00000000-0000-0000-0000-0000000000a1','admin@t'),('00000000-0000-0000-0000-0000000000e1','meca@t');
insert into public.profiles(id,login,nom,role) values ('00000000-0000-0000-0000-0000000000a1','kessie','Admin','admin'),('00000000-0000-0000-0000-0000000000e1','meca1','Meca','meca');
insert into public.clients(id,data) values ('1','{"nom":"Koffi","tel":"+225 07 00 00 00 01","email":"Koffi@Test.ci"}'),('2','{"nom":"Awa","tel":"0700000002"}');
insert into public.vehicles(id,data) values ('10','{"plaque":"1234 AB 01","marque":"Toyota","client_id":1,"km":142000,"carnet":{"entries":[]}}'),('20','{"plaque":"9999 ZZ 01","marque":"Kia","client_id":2}');
insert into public.interventions(id,data) values ('OR-1','{"client_id":1,"date":"2026-11-01","statut":"Terminé","montant":50000,"note_interne":"SECRET"}'),('OR-2','{"client_id":2,"date":"2026-11-02"}');
insert into public.factures(id,data) values ('F-1','{"client_id":1,"montant":50000,"statut":"Payée"}'),('F-2','{"client_id":2,"montant":1}');

create function pg_temp.as_user(uid text, stmt text) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
  execute 'set local role authenticated';
  begin execute stmt; exception when others then reset role; return sqlerrm; end;
  reset role; return 'OK';
end $$;
create function pg_temp.t(name text, uid text, stmt text, expect_err text) returns void language plpgsql as $$
declare r text := pg_temp.as_user(uid, stmt);
begin insert into res values (name, case when expect_err is null then r = 'OK' else r like '%' || expect_err || '%' end, r); end $$;
create function pg_temp.chk(name text, cond boolean) returns void language sql as $$ insert into res values (name, coalesce(cond,false), null) $$;

select pg_temp.t('admin définit un code', '00000000-0000-0000-0000-0000000000a1', $$select public.portail_definir_code('1','Code-Test-2026')$$, null);
select pg_temp.t('mécanicien refusé', '00000000-0000-0000-0000-0000000000e1', $$select public.portail_definir_code('2','Code-Test-2026')$$, 'refusé');
select pg_temp.t('code trop court refusé', '00000000-0000-0000-0000-0000000000a1', $$select public.portail_definir_code('2','abc')$$, '8 caractères');
select pg_temp.t('client inconnu refusé', '00000000-0000-0000-0000-0000000000a1', $$select public.portail_definir_code('99','Code-Test-2026')$$, 'introuvable');

set local role anon;
do $$ begin begin perform 1 from public.portail_acces; insert into res values ('anon: portail_acces fermé', false, null); exception when others then insert into res values ('anon: portail_acces fermé', true, sqlerrm); end; end $$;
do $$ begin begin perform 1 from public.clients; insert into res values ('anon: clients fermé', false, null); exception when others then insert into res values ('anon: clients fermé', true, sqlerrm); end; end $$;
select pg_temp.chk('connexion par e-mail', (public.portail_connexion('koffi@test.ci','Code-Test-2026')->>'ok')::boolean);
select pg_temp.chk('connexion par téléphone (format différent)', (public.portail_connexion('07 00 00 00 01','Code-Test-2026')->>'ok')::boolean);
select pg_temp.chk('connexion par plaque', (public.portail_connexion('1234ab01','Code-Test-2026')->>'ok')::boolean);
select pg_temp.chk('mauvais code refusé', (public.portail_connexion('koffi@test.ci','Mauvais-Code-1')->>'ok')::boolean = false);
select pg_temp.chk('client sans code refusé', (public.portail_connexion('0700000002','Code-Test-2026')->>'ok')::boolean = false);
select pg_temp.chk('isolation : seulement ses véhicules', jsonb_array_length(public.portail_connexion('koffi@test.ci','Code-Test-2026')->'vehicles') = 1);
select pg_temp.chk('isolation : seulement ses factures', (public.portail_connexion('koffi@test.ci','Code-Test-2026')->'factures'->0->>'id') = 'F-1' and jsonb_array_length(public.portail_connexion('koffi@test.ci','Code-Test-2026')->'factures') = 1);
select pg_temp.chk('champs internes non exposés', position('SECRET' in public.portail_connexion('koffi@test.ci','Code-Test-2026')::text) = 0);
-- blocage après 5 échecs
select public.portail_connexion('attaque@x.ci','Mauvais-Code-1') from generate_series(1,5);
select pg_temp.chk('blocage après 5 échecs', public.portail_connexion('attaque@x.ci','Code-Test-2026')->>'erreur' = 'bloque');
reset role;
select pg_temp.chk('journal alimenté', (select count(*) from public.portail_journal where evenement in ('connexion','echec','bloque')) >= 8);
select pg_temp.chk('code stocké hashé (bcrypt)', (select code_hash like '$2%' from public.portail_acces where client_id='1'));
select pg_temp.t('admin révoque', '00000000-0000-0000-0000-0000000000a1', $$select public.portail_revoquer('1')$$, null);
set local role anon;
select pg_temp.chk('accès révoqué refusé', (public.portail_connexion('koffi@test.ci','Code-Test-2026')->>'ok')::boolean = false);
reset role;

select name, case when ok then 'OK' else 'ECHEC' end as resultat, detail from res order by ctid;
select count(*) filter (where not ok) as echecs from res;
rollback;
