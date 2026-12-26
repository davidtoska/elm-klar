module Copy.Dashboards exposing (added, aggregation, aggregationName, back, backToView, cancel, columns, conflict, create, created, dashboard, delete, deleteBody, deleteTitle, deleted, description, didDescription, didRemove, didRename, didReorder, didSpan, didTitle, edit, editQuery, editQueryOf, editing, empty, emptyBody, explore, exploreLead, filterService, groupLabel, groupName, keepMine, kindLabel, kindName, latestValue, lead, lengthPanel, lengthTitle, loadCritical, loadHigh, loadNormal, meanOver, metricLabel, metricName, newDashboard, noDashboards, noDashboardsBody, noServices, noneOfYours, oneNumber, openExplorer, openPanel, owner, panelChanged, panelGone, panelTitle, panelTitleOf, panels, panelsAria, preview, rateNote, remove, save, saveTo, saved, scopeAria, shownOf, star, starShort, starred, team, title, titleBy, updatePanel, updated, updating, useTheirs, width)

{-| The words of the metricLabel explorer and the dashboards (screen 27).
-}

import Copy.Alerts as Alerts
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


exploreLead : Locale -> String
exploreLead l =
    pick l "One metric, cut and drawn as you like. The address holds the whole query." "Én måling, delt opp og tegnet slik du vil. Adressen holder hele spørringen."


metricLabel : Locale -> String
metricLabel l =
    pick l "Metric" "Måling"


aggregation : Locale -> String
aggregation l =
    pick l "Combine services by" "Slå sammen tjenester med"


groupLabel : Locale -> String
groupLabel l =
    pick l "One series per" "Én serie per"


kindLabel : Locale -> String
kindLabel l =
    pick l "Drawn as" "Tegnet som"


scopeAria : Locale -> String
scopeAria l =
    pick l "Services in the query" "Tjenester i spørringen"


rateNote : Locale -> String
rateNote l =
    pick l "An error rate is always the errors over the requests of the whole group." "En feilrate er alltid feilene delt på forespørslene i hele gruppen."


oneNumber : Locale -> String
oneNumber l =
    pick l "One number for all the chosen services, so the grouping is not used." "Ett tall for alle de valgte tjenestene, så grupperingen brukes ikke."


saveTo : Locale -> String
saveTo l =
    pick l "Save to dashboard" "Lagre på dashbord"


updatePanel : Locale -> String
updatePanel l =
    pick l "Update panel" "Oppdater panelet"


updating : Locale -> String -> String -> String
updating l s t =
    pick l ("Changing the panel \"" ++ s ++ "\" on " ++ t ++ ".") ("Endrer panelet «" ++ s ++ "» på " ++ t ++ ".")


panelGone : Locale -> String
panelGone l =
    pick l "The panel is no longer on the dashboard. Save the query as a new panel instead." "Panelet finnes ikke lenger på dashbordet. Lagre spørringen som et nytt panel i stedet."


{-| Met at `updatePanel`.
-}
panelChanged : Locale -> String
panelChanged l =
    pick l "Someone else changed the query of this panel first. Press Update panel again to put yours in its place, or open the dashboard to see theirs." "Noen andre endret spørringen i dette panelet først. Trykk Oppdater panelet igjen for å sette inn din, eller åpne dashbordet for å se deres."


updated : Locale -> String -> String
updated l s =
    pick l ("Updated " ++ s ++ ".") ("Oppdaterte " ++ s ++ ".")


added : Locale -> String -> String -> String
added l s t =
    pick l ("Added " ++ s ++ " to " ++ t ++ ".") ("La til " ++ s ++ " på " ++ t ++ ".")


dashboard : Locale -> String
dashboard l =
    pick l "Dashboard" "Dashbord"


noneOfYours : Locale -> String
noneOfYours l =
    pick l "Your teams have no dashboard yet. Make one under Dashboards first." "Teamene dine har ikke noe dashbord ennå. Lag ett under Dashbord først."


panelTitle : Locale -> String
panelTitle l =
    pick l "Panel title" "Panelets tittel"


save : Locale -> String
save l =
    pick l "Save" "Lagre"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


lead : Locale -> String
lead l =
    pick l "Charts your teams keep together. Starred ones come first." "Diagrammer teamene dine samler. De med stjerne kommer først."


newDashboard : Locale -> String
newDashboard l =
    pick l "New dashboard" "Nytt dashbord"


create : Locale -> String
create l =
    pick l "Create dashboard" "Opprett dashbord"


noDashboards : Locale -> String
noDashboards l =
    pick l "No dashboards yet" "Ingen dashbord ennå"


noDashboardsBody : Locale -> String
noDashboardsBody l =
    pick l "A dashboard holds up to 24 charts under one time range." "Et dashbord holder opptil 24 diagrammer under én tidsperiode."


title : Locale -> String
title l =
    pick l "Title" "Tittel"


description : Locale -> String
description l =
    pick l "Description" "Beskrivelse"


team : Locale -> String
team l =
    pick l "Team" "Team"


panels : Locale -> String
panels l =
    pick l "Panels" "Paneler"


owner : Locale -> String
owner l =
    pick l "Made by" "Laget av"


star : Locale -> String -> String
star l s =
    pick l ("Star " ++ s) ("Gi stjerne til " ++ s)


starred : Locale -> String
starred l =
    pick l "Starred" "Stjerne"


starShort : Locale -> String
starShort l =
    pick l "Star" "Gi stjerne"


created : Locale -> String -> String
created l s =
    pick l ("Created " ++ s ++ ".") ("Opprettet " ++ s ++ ".")


saved : Locale -> String -> String
saved l s =
    pick l ("Saved " ++ s ++ ".") ("Lagret " ++ s ++ ".")


deleted : Locale -> String -> String
deleted l s =
    pick l ("Deleted " ++ s ++ ".") ("Slettet " ++ s ++ ".")


back : Locale -> String
back l =
    pick l "All dashboards" "Alle dashbord"


backToView : Locale -> String
backToView l =
    pick l "Back to the dashboard" "Tilbake til dashbordet"


edit : Locale -> String
edit l =
    pick l "Edit" "Rediger"


editing : Locale -> String -> String
editing l s =
    pick l ("Edit " ++ s) ("Rediger " ++ s)


delete : Locale -> String
delete l =
    pick l "Delete" "Slett"


deleteTitle : Locale -> String -> String
deleteTitle l s =
    pick l ("Delete " ++ s ++ "?") ("Slette " ++ s ++ "?")


deleteBody : Locale -> String
deleteBody l =
    pick l "The dashboard and its panels are gone for everyone. The measurements stay." "Dashbordet og panelene forsvinner for alle. Målingene blir værende."


empty : Locale -> String
empty l =
    pick l "No panels yet" "Ingen paneler ennå"


emptyBody : Locale -> String
emptyBody l =
    pick l "Find a metric in the explorer and save it here." "Finn en måling i utforskeren og lagre den her."


openExplorer : Locale -> String
openExplorer l =
    pick l "Open the explorer" "Åpne utforskeren"


panelsAria : Locale -> String
panelsAria l =
    pick l "Panels, in order" "Paneler, i rekkefølge"


width : Locale -> String -> String
width l s =
    pick l ("Width of " ++ s) ("Bredden til " ++ s)


{-| Short, so three of them fit on a phone; the control's name says what they are the width of.
-}
columns : Locale -> Int -> String
columns l n =
    String.fromInt n ++ pick l " col." " kol."


editQuery : Locale -> String
editQuery l =
    pick l "Edit query" "Rediger spørringen"


editQueryOf : Locale -> String -> String
editQueryOf l s =
    pick l ("Edit query of " ++ s) ("Rediger spørringen til " ++ s)


remove : Locale -> String -> String
remove l s =
    pick l ("Remove " ++ s) ("Fjern " ++ s)


panelTitleOf : Locale -> String -> String
panelTitleOf l s =
    pick l ("Title of " ++ s) ("Tittelen til " ++ s)


preview : Locale -> String
preview l =
    pick l "Preview" "Forhåndsvisning"


openPanel : Locale -> String -> String
openPanel l s =
    pick l ("Open " ++ s ++ " in the explorer") ("Åpne " ++ s ++ " i utforskeren")


didTitle : Locale -> String
didTitle l =
    pick l "title" "tittel"


didDescription : Locale -> String
didDescription l =
    pick l "description" "beskrivelse"


didRename : Locale -> String
didRename l =
    pick l "panel title" "paneltittel"


didReorder : Locale -> String
didReorder l =
    pick l "order" "rekkefølge"


didSpan : Locale -> String
didSpan l =
    pick l "width" "bredde"


didRemove : Locale -> String
didRemove l =
    pick l "removed panel" "fjernet panel"


lengthTitle : Locale -> String
lengthTitle l =
    pick l "Give the dashboard a title of 1 to 80 characters." "Gi dashbordet en tittel på 1 til 80 tegn."


lengthPanel : Locale -> String
lengthPanel l =
    pick l "Give the panel a title of 1 to 80 characters." "Gi panelet en tittel på 1 til 80 tegn."


conflict : Locale -> String
conflict l =
    pick l "Someone else saved this dashboard while you were editing." "Noen andre lagret dette dashbordet mens du redigerte."


useTheirs : Locale -> String
useTheirs l =
    pick l "Use their version" "Bruk deres versjon"


keepMine : Locale -> String
keepMine l =
    pick l "Save mine over it" "Lagre min over"


shownOf : Locale -> Int -> Int -> String
shownOf l n m =
    pick l ("Shows the " ++ String.fromInt n ++ " highest of " ++ String.fromInt m ++ ".") ("Viser de " ++ String.fromInt n ++ " høyeste av " ++ String.fromInt m ++ ".")


latestValue : Locale -> String
latestValue l =
    pick l "Latest" "Siste"


{-| The zones of a load gauge.
-}
loadNormal : Locale -> String
loadNormal l =
    pick l "Normal" "Normal"


loadHigh : Locale -> String
loadHigh l =
    pick l "High" "Høy"


loadCritical : Locale -> String
loadCritical l =
    pick l "Critical" "Kritisk"


meanOver : Locale -> String
meanOver l =
    pick l "Mean over the period" "Snitt over perioden"


noServices : Locale -> String
noServices l =
    pick l "No services match the filter." "Ingen tjenester passer til filteret."


filterService : Locale -> String
filterService l =
    pick l "Service" "Tjeneste"


explore : Locale -> String
explore l =
    pick l "Explore" "Utforsk"


titleBy : Locale -> String -> String -> String
titleBy l metric group =
    metric ++ pick l " by " " per " ++ String.toLower group


kindName : Locale -> String -> String
kindName l kind =
    case kind of
        "line" ->
            pick l "Lines" "Linjer"

        "area" ->
            pick l "Areas" "Flater"

        "bar" ->
            pick l "Stacked bars" "Stablede stolper"

        "stat" ->
            pick l "One number" "Ett tall"

        "gauge" ->
            pick l "Gauge" "Måler"

        "heatmap" ->
            pick l "Heat map" "Varmekart"

        _ ->
            pick l "Highest, ranked" "Høyeste, rangert"


aggregationName : Locale -> String -> String
aggregationName l agg =
    case agg of
        "sum" ->
            pick l "Sum" "Sum"

        "max" ->
            pick l "Highest" "Høyeste"

        "min" ->
            pick l "Lowest" "Laveste"

        _ ->
            pick l "Average" "Snitt"


groupName : Locale -> String -> String
groupName l group =
    case group of
        "service" ->
            pick l "Service" "Tjeneste"

        "team" ->
            "Team"

        "tier" ->
            pick l "Tier" "Nivå"

        "kind" ->
            pick l "Kind" "Type"

        _ ->
            pick l "All together" "Alle samlet"


{-| "errors" is not one of the metrics an alert rule can watch, so the alerts have no name for it.
-}
metricName : Locale -> String -> String
metricName l metric =
    if metric == "errors" then
        pick l "Errors" "Feil"

    else
        Alerts.metricName l metric
