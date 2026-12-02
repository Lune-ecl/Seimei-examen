-- =============================================================
--  SEIMEI · EXAMENS : base de données Supabase
--  À coller en entier dans Supabase → SQL Editor → New query → Run.
--  Le script peut être relancé sans risque : il ne touche ni aux
--  questions ni aux résultats déjà enregistrés.
--
--  Le dépôt GitHub est public : ce fichier ne contient ni les
--  questions (prive/questions.sql, gardé hors du dépôt) ni le code
--  de la gérance (défini avec definir_code_gerance, voir CLAUDE.md).
-- =============================================================

-- Réglages de l'examen (une seule ligne : Table Editor → reglages)
create table if not exists public.reglages (
  id                    int  primary key default 1 check (id = 1),
  titre                 text not null default 'Examen de passage d’observateur à infirmier',
  nb_eliminatoires      int  not null default 2  check (nb_eliminatoires between 0 and 10),
  nb_questions          int  not null default 15 check (nb_questions between 1 and 60),
  secondes_par_question int  not null default 20 check (secondes_par_question between 5 and 45),
  seuil_reussite        int  not null default 12,       -- bonnes réponses minimum sur nb_questions
  afficher_resultat     boolean not null default false, -- true : le candidat voit son résultat à la fin
  code_gerance_hash     text,                           -- empreinte du code, jamais le code lui-même
  bonus_eliminatoire    int  not null default 5         -- secondes de plus pour les questions éliminatoires
);
insert into public.reglages (id) values (1) on conflict (id) do nothing;

-- Temps par question : réglable dans la gérance, de 5 à 45 secondes
update public.reglages set secondes_par_question = 45 where secondes_par_question > 45;
alter table public.reglages alter column secondes_par_question set default 20;
alter table public.reglages drop constraint if exists reglages_secondes_par_question_check;
alter table public.reglages add constraint reglages_secondes_par_question_check check (secondes_par_question between 5 and 45);

-- Les questions éliminatoires, posées en premier, laissent quelques secondes de plus
alter table public.reglages add column if not exists bonus_eliminatoire int not null default 5;
alter table public.reglages drop constraint if exists reglages_bonus_eliminatoire_check;
alter table public.reglages add constraint reglages_bonus_eliminatoire_check check (bonus_eliminatoire between 0 and 30);

-- Banque de questions (remplie par prive/questions.sql)
create table if not exists public.questions (
  id       text primary key,                  -- E01… éliminatoires, Q01… non éliminatoires
  type     text not null check (type in ('elim', 'std')),
  theme    text not null,
  texte    text not null,
  bonne    text not null,                     -- la bonne réponse
  fausses  text[] not null check (cardinality(fausses) between 1 and 5),
  tri_num  boolean not null default false,    -- choix chiffrés : affichés dans l'ordre croissant
  actif    boolean not null default true      -- false : la question n'est plus tirée
);

-- Passages d'examen
create table if not exists public.passages (
  id        text primary key,                 -- EX-XXXXXXXX
  nom       text not null,
  prenom    text not null,
  debut     timestamptz not null default now(),
  fin       timestamptz,
  statut    text not null default 'En cours' check (statut in ('En cours', 'Terminé')),
  tirage    jsonb not null,                   -- questions tirées et ordre des choix (interne)
  score     int,
  elim      int,
  resultat  text check (resultat in ('Réussi', 'Échoué', 'Éliminé')),
  duree     int,                              -- secondes entre le début et l'envoi
  sorties   int  not null default 0,          -- sorties de la page pendant l'examen
  alertes   text not null default '',
  detail    jsonb,                            -- question, réponse donnée, bonne réponse, temps
  secondes  int,                              -- temps par question en vigueur au démarrage
  reponses_elim jsonb not null default '{}',  -- réponses aux éliminatoires déjà vérifiées (définitives)
  arret_elim    boolean not null default false, -- examen arrêté net sur une mauvaise réponse éliminatoire
  sorties_detail   jsonb not null default '[]',  -- [{"q": question (0 = la 1re, -1 = compte à rebours), "ms": temps hors de la page}]
  resultat_gerance text,                         -- décision de la gérance : remplace le résultat calculé à l'affichage
  note_gerance     text not null default '',
  decide_le        timestamptz
);
create index if not exists passages_par_debut on public.passages (debut desc);
alter table public.passages add column if not exists secondes int;
alter table public.passages add column if not exists reponses_elim jsonb not null default '{}';
alter table public.passages add column if not exists arret_elim boolean not null default false;
alter table public.passages add column if not exists sorties_detail jsonb not null default '[]';
alter table public.passages add column if not exists resultat_gerance text;
alter table public.passages add column if not exists note_gerance text not null default '';
alter table public.passages add column if not exists decide_le timestamptz;
alter table public.passages drop constraint if exists passages_resultat_gerance_check;
alter table public.passages add constraint passages_resultat_gerance_check
  check (resultat_gerance in ('Réussi', 'Échoué', 'Éliminé', 'Triche'));

-- Essais ratés du code de la gérance (freine les essais à répétition)
create table if not exists public.essais_code (
  id  bigint generated always as identity primary key,
  le  timestamptz not null default now()
);

-- Changements ponctuels déjà appliqués : un nouveau lancement du script ne les refait pas
create table if not exists public.migrations (
  nom text primary key,
  le  timestamptz not null default now()
);

-- Réveil automatique : la tâche GitHub « Garder la base éveillée » écrit ici chaque matin,
-- pour que Supabase ne mette pas le projet gratuit en pause (une semaine sans activité en base)
create table if not exists public.reveil (
  id      int primary key default 1 check (id = 1),
  dernier timestamptz not null default now(),
  nb      bigint not null default 1
);

-- Temps par question passé de 15 à 20 secondes, une seule fois ; ensuite la gérance le règle
do $$
begin
  insert into public.migrations (nom) values ('temps-20-secondes');
  update public.reglages set secondes_par_question = 20 where id = 1;
exception when unique_violation then
  null;
end $$;

-- Sécurité : personne ne lit ni n'écrit les tables directement.
-- Le site passe uniquement par les fonctions plus bas.
alter table public.reglages    enable row level security;
alter table public.questions   enable row level security;
alter table public.passages    enable row level security;
alter table public.essais_code enable row level security;
alter table public.migrations  enable row level security;
alter table public.reveil      enable row level security;
revoke all on table public.reglages, public.questions, public.passages, public.essais_code, public.migrations, public.reveil
  from anon, authenticated;

-- =============================================================
--  Outils internes (non appelables depuis le site)
-- =============================================================

create or replace function public.seimei_nettoyer(p text)
returns text language sql immutable set search_path = ''
as $$
  select left(btrim(regexp_replace(regexp_replace(coalesce(p, ''), '[[:cntrl:]]', '', 'g'), '\s+', ' ', 'g')), 40);
$$;

create or replace function public.seimei_premier_nombre(p text)
returns int language sql immutable set search_path = ''
as $$
  select coalesce((regexp_match(p, '\d{1,9}'))[1]::int, 0);
$$;

create or replace function public.seimei_empreinte(p text)
returns text language sql immutable set search_path = ''
as $$
  select encode(sha256(convert_to(coalesce(p, ''), 'UTF8')), 'hex');
$$;

-- Null si le code est bon, sinon le message à afficher. Un essai raté est noté
-- (la fonction renvoie un message au lieu d'une erreur pour que la note soit gardée).
create or replace function public.seimei_controle_code(p_code text)
returns text language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_empreinte text;
begin
  select code_gerance_hash into v_empreinte from public.reglages where id = 1;
  if v_empreinte is null then
    return 'Le code de la gérance n’est pas encore défini dans Supabase.';
  end if;
  delete from public.essais_code where le < now() - interval '1 day';
  if (select count(*) from public.essais_code where le > now() - interval '15 minutes') >= 30 then
    return 'Trop d’essais ratés : réessayez dans 15 minutes.';
  end if;
  if public.seimei_empreinte(p_code) = v_empreinte then
    return null;
  end if;
  insert into public.essais_code default values;
  perform pg_sleep(1);
  return 'Code d’accès incorrect.';
end $$;

-- Nettoie la liste des sorties de page envoyée par le navigateur : 100 au plus,
-- question entre -1 (compte à rebours) et la dernière, temps entre 0 et 1 h (ou inconnu).
create or replace function public.seimei_sorties(p jsonb, p_nb int)
returns jsonb language sql immutable set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('q', s.q, 'ms', s.ms) order by s.n), '[]')
  from (
    select x.n,
      case when jsonb_typeof(x.e -> 'q') = 'number'
           then least(greatest((x.e ->> 'q')::numeric, -1), p_nb - 1)::int end as q,
      case when jsonb_typeof(x.e -> 'ms') = 'number'
           then least(greatest((x.e ->> 'ms')::numeric, 0), 3600000)::int end as ms
    from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality as x(e, n)
    where x.n <= 100
  ) s
  where s.q is not null;
$$;

create or replace function public.seimei_reponse_candidat(p_id text, p_resultat text, p_score int, p_elim int)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select case when r.afficher_resultat
    then jsonb_build_object('id', p_id, 'resultat', p_resultat, 'score', p_score, 'elim', p_elim,
                            'nbQuestions', r.nb_questions, 'nbElim', r.nb_eliminatoires)
    else jsonb_build_object('id', p_id)
  end
  from public.reglages r where r.id = 1;
$$;

-- À lancer soi-même dans le SQL Editor (jamais depuis le site) :
--   select public.definir_code_gerance('ton-code-secret');
create or replace function public.definir_code_gerance(p_code text)
returns text language plpgsql volatile security definer set search_path = ''
as $$
begin
  if length(coalesce(p_code, '')) < 6 then
    raise exception 'Choisis un code d’au moins 6 caractères.';
  end if;
  update public.reglages set code_gerance_hash = public.seimei_empreinte(p_code) where id = 1;
  delete from public.essais_code;
  return 'Code de la gérance enregistré.';
end $$;

-- =============================================================
--  Fonctions appelées par le site
-- =============================================================

create or replace function public.infos_examen()
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('titre', titre, 'nbElim', nb_eliminatoires,
                            'nbQuestions', nb_questions, 'secondes', secondes_par_question,
                            'bonusElim', bonus_eliminatoire)
  from public.reglages where id = 1;
$$;

-- Tire les questions, ouvre le passage et renvoie l'examen SANS les bonnes réponses.
-- Les éliminatoires viennent en premier et laissent bonus_eliminatoire secondes de plus.
create or replace function public.demarrer_examen(p_nom text, p_prenom text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  r          public.reglages;
  q          public.questions;
  v_nom      text := public.seimei_nettoyer(p_nom);
  v_prenom   text := public.seimei_nettoyer(p_prenom);
  v_id       text;
  v_choix    text[];
  v_ordre    int[];
  v_secondes int;
  v_tirage   jsonb := '[]';
  v_liste    jsonb := '[]';
begin
  if v_nom = '' or v_prenom = '' then
    raise exception 'Indiquez votre nom et votre prénom.';
  end if;
  if (select count(*) from public.passages where debut > now() - interval '1 minute') >= 30 then
    raise exception 'Trop d’examens lancés en même temps : réessayez dans une minute.';
  end if;
  select * into r from public.reglages where id = 1;

  for q in
    select * from (
      (select * from public.questions where type = 'elim' and actif order by random() limit r.nb_eliminatoires)
      union all
      (select * from public.questions where type = 'std' and actif order by random() limit r.nb_questions)
    ) t
    order by (t.type = 'std'), random()              -- éliminatoires d'abord
  loop
    v_choix := array[q.bonne] || q.fausses;          -- position 1 = bonne réponse
    select array_agg(i order by case when q.tri_num then public.seimei_premier_nombre(v_choix[i]) end, random())
      into v_ordre
      from generate_subscripts(v_choix, 1) as i;
    v_secondes := r.secondes_par_question + case when q.type = 'elim' then r.bonus_eliminatoire else 0 end;
    v_tirage := v_tirage || jsonb_build_object('id', q.id, 'type', q.type, 'ordre', to_jsonb(v_ordre), 'secondes', v_secondes);
    v_liste := v_liste || jsonb_build_object(
      'type', q.type, 'theme', q.theme, 'texte', q.texte, 'secondes', v_secondes,
      'options', (select jsonb_agg(v_choix[o.i] order by o.n) from unnest(v_ordre) with ordinality as o(i, n)));
  end loop;

  if jsonb_array_length(v_liste) = 0 then
    raise exception 'La banque de questions est vide.';
  end if;

  v_id := 'EX-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 8));
  insert into public.passages (id, nom, prenom, tirage, secondes)
    values (v_id, v_nom, v_prenom, v_tirage, r.secondes_par_question);
  return jsonb_build_object('id', v_id, 'secondes', r.secondes_par_question, 'questions', v_liste);
end $$;

-- Corrige le passage jusqu'à la question p_dernier (null = toutes, numérotées à partir de 0) et le
-- termine. Les réponses aux éliminatoires déjà vérifiées par le serveur (reponses_elim) priment
-- sur celles envoyées par le navigateur. Appelée par terminer_examen et repondre_eliminatoire,
-- qui ont déjà verrouillé la ligne du passage. p_sorties_detail : où le candidat a quitté la page.
drop function if exists public.seimei_corriger(text, jsonb, int, int);
create or replace function public.seimei_corriger(p_id text, p_reponses jsonb, p_sorties int, p_dernier int, p_sorties_detail jsonb)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  r          public.reglages;
  p          public.passages;
  q          public.questions;
  t          record;
  v_choix    text[];
  v_rep      jsonb;
  v_c        int;
  v_k        int;
  v_ms       int;
  v_ok       boolean;
  v_type     text;
  v_limite   int;
  v_total    int := 0;
  v_score    int := 0;
  v_elim     int := 0;
  v_nb_elim  int := 0;
  v_trop_lent boolean := false;
  v_duree    int;
  v_max      int;
  v_alertes  text[] := '{}';
  v_detail   jsonb := '[]';
  v_resultat text;
  v_sorties  jsonb;
begin
  select * into p from public.passages where id = p_id;
  select * into r from public.reglages where id = 1;

  for t in select e.item, e.n from jsonb_array_elements(p.tirage) with ordinality as e(item, n) loop
    exit when p_dernier is not null and t.n - 1 > p_dernier;
    v_type := t.item ->> 'type';
    -- temps de cette question : fixé au tirage (anciens passages : temps du passage, + bonus si éliminatoire)
    v_limite := 1000 * coalesce((t.item ->> 'secondes')::int,
      coalesce(p.secondes, r.secondes_par_question) + case when v_type = 'elim' then r.bonus_eliminatoire else 0 end);
    v_total := v_total + v_limite / 1000;
    if v_type = 'elim' then
      v_nb_elim := v_nb_elim + 1;
    end if;
    select * into q from public.questions where id = t.item ->> 'id';
    if q.id is null then
      v_detail := v_detail || jsonb_build_object('qid', t.item ->> 'id', 'type', v_type, 'theme', '—',
        'question', '(question retirée de la banque)', 'options', null, 'choix', null,
        'reponse', null, 'bonne', '—', 'correct', false, 'ms', 0);
      continue;
    end if;

    v_choix := array[q.bonne] || q.fausses;
    v_rep := coalesce(p.reponses_elim -> ((t.n - 1)::text), p_reponses -> (t.n::int - 1), '{}');
    v_c := case when jsonb_typeof(v_rep -> 'choix') = 'number' then floor((v_rep ->> 'choix')::numeric)::int end;
    v_k := case when v_c between 0 and jsonb_array_length(t.item -> 'ordre') - 1
                then (t.item -> 'ordre' ->> v_c)::int end;
    v_ok := coalesce(v_k = 1, false);
    v_ms := case when jsonb_typeof(v_rep -> 'ms') = 'number'
                 then greatest(0, least(round((v_rep ->> 'ms')::numeric), 3600000))::int else 0 end;
    if v_ms > v_limite + 1000 then
      v_trop_lent := true;
    end if;
    if v_ok then
      if v_type = 'elim' then v_elim := v_elim + 1; else v_score := v_score + 1; end if;
    end if;
    -- options : les choix dans l'ordre où le candidat les a vus ; choix : la position qu'il a cochée
    v_detail := v_detail || jsonb_build_object('qid', q.id, 'type', v_type, 'theme', q.theme, 'question', q.texte,
      'options', (select jsonb_agg(v_choix[o.k::int] order by o.n)
                    from jsonb_array_elements_text(t.item -> 'ordre') with ordinality as o(k, n)),
      'choix', case when v_k is null then null else v_c end,
      'reponse', case when v_k is null then null else v_choix[v_k] end,
      'bonne', q.bonne, 'correct', v_ok, 'ms', least(v_ms, v_limite));
  end loop;

  v_duree := round(extract(epoch from now() - p.debut))::int;
  v_max := v_total + 60;
  if v_duree > v_max then
    v_alertes := v_alertes || format('Envoi tardif : %s s entre le début et l’envoi (%s s au maximum attendus)', v_duree, v_max);
  end if;
  if v_trop_lent then
    v_alertes := v_alertes || 'Temps de réponse supérieur à la limite (page modifiée ?)'::text;
  end if;
  v_resultat := case when v_elim < v_nb_elim then 'Éliminé'
                     when v_score >= r.seuil_reussite then 'Réussi'
                     else 'Échoué' end;

  v_sorties := public.seimei_sorties(p_sorties_detail, jsonb_array_length(p.tirage));
  update public.passages set
    fin = now(), statut = 'Terminé', score = v_score, elim = v_elim, resultat = v_resultat,
    duree = v_duree, sorties = greatest(0, least(greatest(coalesce(p_sorties, 0), jsonb_array_length(v_sorties)), 999)),
    sorties_detail = v_sorties,
    alertes = array_to_string(v_alertes, ' · '), detail = v_detail,
    arret_elim = p_dernier is not null and p_dernier < jsonb_array_length(p.tirage) - 1
  where id = p.id;

  return public.seimei_reponse_candidat(p.id, v_resultat, v_score, v_elim);
end $$;

-- Fin de l'examen. p_reponses[i] = {"choix": index affiché ou null, "ms": temps}.
-- Un second envoi du même passage renvoie le premier résultat sans rien changer.
-- p_sorties_detail est facultatif : les pages ouvertes avant cette version ne l'envoient pas.
drop function if exists public.terminer_examen(text, jsonb, int);
create or replace function public.terminer_examen(p_id text, p_reponses jsonb, p_sorties int, p_sorties_detail jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  p public.passages;
begin
  select * into p from public.passages where id = p_id for update;
  if not found then
    raise exception 'Passage introuvable. Recommencez l’examen depuis l’accueil.';
  end if;
  if p.statut = 'Terminé' then
    return public.seimei_reponse_candidat(p.id, p.resultat, p.score, p.elim);
  end if;
  return public.seimei_corriger(p_id, coalesce(p_reponses, '[]'), p_sorties, null, p_sorties_detail);
end $$;

-- Réponse à une question éliminatoire, vérifiée tout de suite. La première réponse envoyée est
-- définitive. Bonne : {"correct": true}. Mauvaise ou temps écoulé : l'examen s'arrête net et
-- est enregistré « Éliminé » ({"elimine": true, "id": …}).
drop function if exists public.repondre_eliminatoire(text, int, int, int, int);
create or replace function public.repondre_eliminatoire(p_id text, p_index int, p_choix int, p_ms int, p_sorties int,
                                                        p_sorties_detail jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  p     public.passages;
  t     jsonb;
  v_rep jsonb;
  v_c   int;
  v_k   int;
begin
  select * into p from public.passages where id = p_id for update;
  if not found then
    raise exception 'Passage introuvable. Recommencez l’examen depuis l’accueil.';
  end if;
  if p.statut = 'Terminé' then
    return public.seimei_reponse_candidat(p.id, p.resultat, p.score, p.elim)
      || jsonb_build_object('elimine', p.resultat = 'Éliminé');
  end if;
  t := case when p_index >= 0 then p.tirage -> p_index end;
  if t is null or t ->> 'type' <> 'elim' then
    raise exception 'Cette question n’est pas éliminatoire.';
  end if;

  v_rep := p.reponses_elim -> (p_index::text);
  if v_rep is null then
    v_rep := jsonb_build_object('choix', p_choix, 'ms', greatest(0, coalesce(p_ms, 0)));
    update public.passages set reponses_elim = reponses_elim || jsonb_build_object(p_index::text, v_rep)
      where id = p_id;
  end if;
  v_c := case when jsonb_typeof(v_rep -> 'choix') = 'number' then (v_rep ->> 'choix')::int end;
  v_k := case when v_c between 0 and jsonb_array_length(t -> 'ordre') - 1 then (t -> 'ordre' ->> v_c)::int end;
  if coalesce(v_k = 1, false) then
    return jsonb_build_object('correct', true);
  end if;
  return public.seimei_corriger(p_id, '[]', p_sorties, p_index, p_sorties_detail) || jsonb_build_object('elimine', true);
end $$;

-- Tous les passages, du plus récent au plus ancien (onglet Gérance).
create or replace function public.lire_resultats(p_code text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur text := public.seimei_controle_code(p_code);
  r        public.reglages;
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  select * into r from public.reglages where id = 1;
  return jsonb_build_object(
    'seuil', r.seuil_reussite, 'nbQuestions', r.nb_questions, 'nbElim', r.nb_eliminatoires,
    'secondes', r.secondes_par_question, 'bonusElim', r.bonus_eliminatoire,
    'reveil', (select floor(extract(epoch from v.dernier) * 1000) from public.reveil v where v.id = 1),
    'passages', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'nom', p.nom, 'prenom', p.prenom, 'statut', p.statut,
        'debut', floor(extract(epoch from p.debut) * 1000),
        'fin', floor(extract(epoch from p.fin) * 1000),
        'score', p.score, 'elim', p.elim, 'resultat', p.resultat, 'duree', p.duree,
        'sorties', p.sorties, 'alertes', p.alertes, 'secondes', p.secondes, 'arrete', p.arret_elim,
        'sortiesDetail', p.sorties_detail, 'resultatGerance', p.resultat_gerance, 'noteGerance', p.note_gerance,
        'decideLe', floor(extract(epoch from p.decide_le) * 1000),
        'detail', coalesce(p.detail, '[]'))
        order by p.debut desc)
      from public.passages p), '[]'));
end $$;

create or replace function public.supprimer_passage(p_code text, p_id text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur text := public.seimei_controle_code(p_code);
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  delete from public.passages where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- =============================================================
--  Banque de questions (onglet Gérance → Banque de questions)
-- =============================================================

create or replace function public.lire_questions(p_code text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur text := public.seimei_controle_code(p_code);
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  return jsonb_build_object('questions', coalesce((
    select jsonb_agg(jsonb_build_object('id', q.id, 'type', q.type, 'theme', q.theme, 'texte', q.texte,
      'bonne', q.bonne, 'fausses', to_jsonb(q.fausses), 'triNum', q.tri_num, 'actif', q.actif)
      order by q.type, length(q.id), q.id)
    from public.questions q), '[]'));
end $$;

-- Ajoute une question (sans « id ») ou modifie celle dont l'id est donné.
-- p_question = {"id", "type": "elim"|"std", "theme", "texte", "bonne", "fausses": [3 textes], "triNum", "actif"}
create or replace function public.enregistrer_question(p_code text, p_question jsonb)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur  text := public.seimei_controle_code(p_code);
  v_id      text := nullif(btrim(coalesce(p_question ->> 'id', '')), '');
  v_type    text := p_question ->> 'type';
  v_theme   text := left(btrim(coalesce(p_question ->> 'theme', '')), 60);
  v_texte   text := left(btrim(coalesce(p_question ->> 'texte', '')), 300);
  v_bonne   text := left(btrim(coalesce(p_question ->> 'bonne', '')), 200);
  v_tri     boolean := coalesce(p_question ->> 'triNum', 'false') = 'true';
  v_actif   boolean := coalesce(p_question ->> 'actif', 'true') = 'true';
  v_fausses text[] := '{}';
  v_prefixe text;
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  if v_type is null or v_type not in ('elim', 'std') then
    return jsonb_build_object('erreur', 'Choisis la liste : question non éliminatoire ou éliminatoire.');
  end if;
  if jsonb_typeof(p_question -> 'fausses') = 'array' then
    select coalesce(array_agg(left(btrim(f.x), 200) order by f.n), '{}') into v_fausses
      from jsonb_array_elements_text(p_question -> 'fausses') with ordinality as f(x, n)
      where btrim(f.x) <> '';
  end if;
  if v_texte = '' then
    return jsonb_build_object('erreur', 'Écris la question.');
  end if;
  if v_bonne = '' then
    return jsonb_build_object('erreur', 'Indique la bonne réponse.');
  end if;
  if cardinality(v_fausses) <> 3 then
    return jsonb_build_object('erreur', 'Indique trois mauvaises réponses.');
  end if;
  if (select count(distinct lower(x)) from unnest(array[v_bonne] || v_fausses) as x) <> 4 then
    return jsonb_build_object('erreur', 'Les quatre réponses doivent être différentes.');
  end if;
  if v_theme = '' then
    return jsonb_build_object('erreur', 'Indique le thème de la question.');
  end if;

  if v_id is null then
    v_prefixe := case when v_type = 'elim' then 'E' else 'Q' end;
    select v_prefixe || lpad((coalesce(max(substring(id from 2)::int), 0) + 1)::text, 2, '0')
      into v_id
      from public.questions where id ~ ('^' || v_prefixe || '[0-9]{1,6}$');
    insert into public.questions (id, type, theme, texte, bonne, fausses, tri_num, actif)
      values (v_id, v_type, v_theme, v_texte, v_bonne, v_fausses, v_tri, v_actif);
  else
    update public.questions
      set type = v_type, theme = v_theme, texte = v_texte, bonne = v_bonne,
          fausses = v_fausses, tri_num = v_tri, actif = v_actif
      where id = v_id;
    if not found then
      return jsonb_build_object('erreur', 'Cette question n’existe plus : actualise la liste.');
    end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Les résultats déjà enregistrés gardent le texte de la question supprimée.
create or replace function public.supprimer_question(p_code text, p_id text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur text := public.seimei_controle_code(p_code);
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  delete from public.questions where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Décision de la gérance sur un passage : 'Réussi', 'Échoué', 'Éliminé' ou 'Triche', avec un motif.
-- p_resultat null : revenir au résultat calculé. Le résultat calculé n'est jamais modifié.
create or replace function public.modifier_resultat(p_code text, p_id text, p_resultat text, p_note text)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur text := public.seimei_controle_code(p_code);
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  if p_resultat is not null and p_resultat not in ('Réussi', 'Échoué', 'Éliminé', 'Triche') then
    return jsonb_build_object('erreur', 'Choisis Réussi, Échoué, Éliminé ou Triche.');
  end if;
  update public.passages set
    resultat_gerance = p_resultat,
    note_gerance = case when p_resultat is null then '' else left(btrim(coalesce(p_note, '')), 300) end,
    decide_le = case when p_resultat is null then null else now() end
  where id = p_id;
  if not found then
    return jsonb_build_object('erreur', 'Ce passage n’existe plus : actualise la liste.');
  end if;
  return jsonb_build_object('ok', true, 'resultat', p_resultat);
end $$;

-- =============================================================
--  Réglages (onglet Gérance → Réglages)
-- =============================================================

-- p_reglages = {"secondes": 5 à 45}. S'applique aux examens commencés ensuite.
create or replace function public.modifier_reglages(p_code text, p_reglages jsonb)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_erreur   text := public.seimei_controle_code(p_code);
  v_secondes numeric;
begin
  if v_erreur is not null then
    return jsonb_build_object('erreur', v_erreur);
  end if;
  if p_reglages ? 'secondes' then
    if jsonb_typeof(p_reglages -> 'secondes') <> 'number' then
      return jsonb_build_object('erreur', 'Indique un nombre de secondes.');
    end if;
    v_secondes := round((p_reglages ->> 'secondes')::numeric);
    if v_secondes < 5 or v_secondes > 45 then
      return jsonb_build_object('erreur', 'Le temps par question doit être compris entre 5 et 45 secondes.');
    end if;
    update public.reglages set secondes_par_question = v_secondes::int where id = 1;
  end if;
  return (select jsonb_build_object('ok', true, 'secondes', secondes_par_question) from public.reglages where id = 1);
end $$;

-- =============================================================
--  Réveil automatique (.github/workflows/garder-base-eveillee.yml)
-- =============================================================

-- Une vraie écriture en base chaque matin : Supabase regarde l'activité en base sur
-- une semaine pour décider d'une pause. Sans code de gérance (la tâche n'a que la clé
-- publique) ; au plus une écriture par minute, l'appeler en boucle ne sert donc à rien.
create or replace function public.reveil_base()
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  r public.reveil;
begin
  insert into public.reveil as v (id, dernier, nb) values (1, now(), 1)
  on conflict (id) do update set dernier = now(), nb = v.nb + 1
    where v.dernier < now() - interval '1 minute';
  select * into r from public.reveil where id = 1;
  return jsonb_build_object('ok', true, 'dernier', floor(extract(epoch from r.dernier) * 1000), 'nb', r.nb);
end $$;

-- =============================================================
--  Droits : le site (rôle anon) n'appelle que les fonctions publiques
-- =============================================================
revoke execute on function
  public.seimei_nettoyer(text), public.seimei_premier_nombre(text), public.seimei_empreinte(text),
  public.seimei_controle_code(text), public.seimei_reponse_candidat(text, text, int, int),
  public.seimei_corriger(text, jsonb, int, int, jsonb), public.seimei_sorties(jsonb, int),
  public.definir_code_gerance(text)
  from public, anon, authenticated;

grant execute on function
  public.infos_examen(), public.demarrer_examen(text, text), public.terminer_examen(text, jsonb, int, jsonb),
  public.repondre_eliminatoire(text, int, int, int, int, jsonb),
  public.lire_resultats(text), public.supprimer_passage(text, text), public.modifier_resultat(text, text, text, text),
  public.lire_questions(text), public.enregistrer_question(text, jsonb), public.supprimer_question(text, text),
  public.modifier_reglages(text, jsonb), public.reveil_base()
  to anon, authenticated;

notify pgrst, 'reload schema';
