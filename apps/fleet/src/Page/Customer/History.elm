module Page.Customer.History exposing (view)

{-| The history of a customer (plan F21): the audit trail as `AuditLog`, each edit with the
fields it changed as a `Diff` (one line per field: the field, then the value).
-}

import Api.Customers exposing (Change, TrailEntry)
import Context exposing (Context)
import Copy
import Copy.Admin as Admin
import Copy.Change as Change
import Copy.Customers as Words
import Copy.Trail as Trail
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Text as Text
import Time


fieldName : Context -> String -> String
fieldName ctx field =
    case field of
        "addresses" ->
            Words.word ctx.locale "addressesSection"

        _ ->
            let
                name =
                    Admin.field ctx.locale field
            in
            if name == field then
                Words.word ctx.locale field

            else
                name


entry : Context -> TrailEntry -> AuditLog.Entry Int
entry ctx e =
    let
        base =
            AuditLog.entry { id = e.id, actor = e.userName, action = Trail.sentence ctx.locale e.summary, at = Time.millisToPosix e.at }

        side pick =
            List.map (\c -> fieldName ctx c.field ++ ": " ++ Change.value ctx.locale c.field (pick c)) e.changes |> String.join "\n"
    in
    if List.isEmpty e.changes then
        base

    else
        AuditLog.withDiff (Diff.lines [] (side .from) (side .to)) base


view : Context -> List TrailEntry -> Html msg
view ctx trail =
    if not (Context.can "audit.read" ctx) then
        Text.muted (Copy.historyHidden ctx.locale)

    else
        AuditLog.view [ AuditLog.id "customer-history", AuditLog.settings ctx.settings ]
            { label = Words.word ctx.locale "trail"
            , ids = Ids.int
            , entries = Remote.Loaded (List.map (entry ctx) trail)
            }
