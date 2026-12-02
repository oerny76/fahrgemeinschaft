-- Vorschlag, NICHT automatisch ausgeführt. Bitte im Supabase SQL Editor einspielen.
-- Zweck: Zugangscode für Pädagogen. Er zeigt nur die Seite ergebnis.html, nur lesend.
--
-- Voraussetzung (schon eingespielt): fg_admin_uebersicht.sql, fg_anmerkung_zustieg_admin.sql,
-- fg_eltern_anzeige.sql (Tabelle admin_zugang, Spalten elternteil_1/2 und eltern_anzeige).
--
-- Sicherheit:
--  * Der Pädagogen-Code steht in einer eigenen Tabelle (RLS ohne Policy, für den öffentlichen Key unlesbar).
--  * Der Code gilt NUR für die neue Funktion fg_ergebnis. Alle Admin-Funktionen prüfen weiter admin_zugang.
--    Mit einem Pädagogen-Code kann also nichts geändert werden und die Admin-Seite bleibt verschlossen.
--  * Die Funktion liefert nur, was die Ergebnis-Seite zeigt: Name des Kindes, Jahrgang, Wohnort, Eltern
--    (Anzeigetext) und die Angaben je Strecke. Die einzelnen Spalten elternteil_1 und elternteil_2 fehlen.
--  * Optional läuft der Code ab (gueltig_bis). Nach dem Ausflug sollten die Codes gelöscht werden.
--  * Auch Admin-Codes funktionieren bei fg_ergebnis (Rolle 'admin'). Nur dann zeigt die Seite den Zurück-Knopf.
--
-- Hinweis: Die Abfrage unten ist eine Kopie der Datenabfrage aus fg_admin_uebersicht (ohne elternteil_1/2).
-- Wer später fg_admin_uebersicht ändert, muss diese Datei bei Bedarf nachziehen.

create table if not exists fahrgemeinschaft.paedagogen_zugang (
  token text primary key default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  notiz text,
  erstellt_am timestamptz not null default now(),
  gueltig_bis timestamptz
);
alter table fahrgemeinschaft.paedagogen_zugang enable row level security;
revoke all on fahrgemeinschaft.paedagogen_zugang from anon, authenticated;

create or replace function public.fg_ergebnis(p_token text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_rolle text;
begin
  if p_token is null then
    raise exception 'Ungültiger Zugangslink.';
  elsif exists (select 1 from fahrgemeinschaft.admin_zugang where token = p_token) then
    v_rolle := 'admin';
  elsif exists (select 1 from fahrgemeinschaft.paedagogen_zugang
                where token = p_token and (gueltig_bis is null or gueltig_bis > now())) then
    v_rolle := 'paedagoge';
  else
    raise exception 'Ungültiger Zugangslink.';
  end if;

  return jsonb_build_object('rolle', v_rolle, 'kinder', coalesce((
    select jsonb_agg(jsonb_build_object(
      'kind_id', k.id,
      'name', k.anzeige_name,
      'jahrgang', k.jahrgang,
      'ort', k.ort,
      'eltern', k.eltern_anzeige,
      'strecken', (
        select jsonb_object_agg(r.richtung, jsonb_build_object(
          'status', b.status,
          'ort_typ', b.ort_typ,
          'ort_text', b.ort_text,
          'anmerkung', b.anmerkung,
          'plaetze_frei', b.plaetze_frei,
          'stationen', b.stationen,
          'aktualisiert_am', b.aktualisiert_am,
          'faehrt_mit', (select f.anzeige_name
                         from fahrgemeinschaft.mitfahrt m
                         join fahrgemeinschaft.kinder f on f.id = m.fahrer_kind_id
                         where m.kind_id = k.id and m.richtung = r.richtung),
          'faehrt_mit_eltern', (select f.eltern_anzeige
                                from fahrgemeinschaft.mitfahrt m
                                join fahrgemeinschaft.kinder f on f.id = m.fahrer_kind_id
                                where m.kind_id = k.id and m.richtung = r.richtung),
          'faehrt_mit_id', (select m.fahrer_kind_id
                            from fahrgemeinschaft.mitfahrt m
                            where m.kind_id = k.id and m.richtung = r.richtung),
          'mitfahrende', (select coalesce(jsonb_agg(
                                    jsonb_build_object('kind_id', mk.id, 'name', mk.anzeige_name,
                                                       'eltern', mk.eltern_anzeige)
                                    order by mk.id), '[]'::jsonb)
                          from fahrgemeinschaft.mitfahrt m
                          join fahrgemeinschaft.kinder mk on mk.id = m.kind_id
                          where m.fahrer_kind_id = k.id and m.richtung = r.richtung)
        ))
        from (values ('hin'), ('rueck')) as r(richtung)
        left join fahrgemeinschaft.bedarf b on b.kind_id = k.id and b.richtung = r.richtung
      )
    ) order by k.id)
    from fahrgemeinschaft.kinder k
  ), '[]'::jsonb));
end $function$;

revoke all on function public.fg_ergebnis(text) from public;
grant execute on function public.fg_ergebnis(text) to anon, authenticated;

-- Code für Pädagogen erzeugen (einmal ausführen, Ergebnis kopieren). Mit Ablauf nach dem Ausflug:
-- insert into fahrgemeinschaft.paedagogen_zugang (notiz, gueltig_bis)
-- values ('Pädagogen Theaterausflug', timestamptz '2026-12-10 00:00:00+01') returning token;
-- Link: https://oerny76.github.io/fahrgemeinschaft/ergebnis.html#p=<TOKEN>
-- Code ungültig machen: delete from fahrgemeinschaft.paedagogen_zugang where token = '<TOKEN>';
-- Alle Codes ansehen (ohne den Code selbst): select notiz, erstellt_am, gueltig_bis from fahrgemeinschaft.paedagogen_zugang;
