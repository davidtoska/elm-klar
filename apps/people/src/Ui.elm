module Ui exposing
    ( block
    , can
    , centered
    , count
    , day
    , expired
    , formatAmount
    , lang
    , month
    , monthShort
    , pick
    , restricted
    , roleLabel
    , settle
    , statCard
    , statusTone
    , t
    )

{-| View helpers several pages share: texts, the failure mapping, status tones and
the page frame of the pages that stand outside the shell.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme


lang : Context -> Locale
lang =
    Context.lang


{-| A text of `Copy`: `t ctx Copy.save`.
-}
t : Context -> (Locale -> String) -> String
t ctx text =
    text (lang ctx)


{-| A text of the newer screens, written beside its use: Norwegian first, then English.
-}
pick : Context -> String -> String -> String
pick ctx nb en =
    Locale.pick (lang ctx) { nb = nb, en = en }


{-| A calendar day of the API ("2026-06-10") as the language writes it in lists, tables and
facts: 10.06.2026 in Norwegian. Running text uses `Copy.Leave.date` with the month spelled out.
-}
day : Context -> String -> String
day ctx iso =
    Date.fromIso iso |> Maybe.map (Format.date (lang ctx)) |> Maybe.withDefault iso


{-| A number with its noun: 1 periode, 2 perioder. The pairs are one and many, Norwegian first.
-}
count : Context -> Int -> ( String, String ) -> ( String, String ) -> String
count ctx n nb en =
    let
        form ( one, many ) =
            if n == 1 then
                one

            else
                many
    in
    Format.int (lang ctx) n ++ " " ++ pick ctx (form nb) (form en)


{-| A month of the API ("2026-06") in a table: juni 2026.
-}
month : Context -> String -> String
month ctx =
    monthWith (Format.dateLong (lang ctx))


{-| A month of the API on the axis of a chart: jun. 26.
-}
monthShort : Context -> String -> String
monthShort ctx iso =
    monthWith (Format.dateShort (lang ctx)) iso
        ++ (if String.length iso == 7 then
                " " ++ String.slice 2 4 iso

            else
                ""
           )


{-| The first day of the month as a date, without its day number.
-}
monthWith : (Date.Date -> String) -> String -> String
monthWith write iso =
    case Date.fromIso (iso ++ "-01") of
        Just first ->
            write first |> String.split " " |> List.drop 1 |> String.join " "

        Nothing ->
            iso


can : Context -> String -> Bool
can ctx permission =
    ctx.can permission


settle : Remote a -> Result Failure a -> Remote a
settle old result =
    Remote.settle old (Result.mapError Api.toProblem result)


{-| The body of a card from one remote answer: the skeleton, the failure with its own retry,
and the data.
-}
block : Context -> msg -> String -> Remote a -> (a -> List (Html msg)) -> List (Html msg)
block ctx retry id remote content =
    RemoteView.view [ RemoteView.id id, RemoteView.onRetry retry, RemoteView.settings ctx.settings ] remote content


{-| A 401 on any request means the session ended.
-}
expired : Result Failure a -> Bool
expired result =
    case result of
        Err failure ->
            failure.status == 401

        Ok _ ->
            False


centered : Settings -> List (Html msg) -> Html msg
centered settings content =
    Settings.scope settings [ Layout.container [ Layout.maxWidth 520, Layout.padding 12 ] content ]


statCard : Settings -> String -> Int -> Icon.Icon -> Html msg
statCard settings label value icon =
    Stat.view [ Stat.label label, Stat.int value, Stat.icon icon, Stat.settings settings ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "active" ->
            Theme.Success

        "approved" ->
            Theme.Success

        "submitted" ->
            Theme.Success

        "on_leave" ->
            Theme.Warning

        "pending" ->
            Theme.Warning

        "draft" ->
            Theme.Warning

        "rejected" ->
            Theme.Danger

        _ ->
            Theme.Neutral


formatAmount : Locale -> Int -> String
formatAmount locale amount =
    let
        separator =
            Locale.thousandSeparator locale

        digits =
            String.fromInt amount |> String.toList |> List.reverse
    in
    digits
        |> List.indexedMap
            (\i c ->
                if i > 0 && modBy 3 i == 0 then
                    String.toList separator ++ [ c ]

                else
                    [ c ]
            )
        |> List.concat
        |> List.reverse
        |> String.fromList


roleLabel : Locale -> String -> String
roleLabel locale role =
    let
        pick_ nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case role of
        "hr" ->
            pick_ "HR-administrator" "HR admin"

        "manager" ->
            pick_ "Leder" "Manager"

        "payroll" ->
            pick_ "Lønn" "Payroll"

        "auditor" ->
            pick_ "Revisor" "Auditor"

        "admin" ->
            pick_ "Systemadministrator" "Administrator"

        _ ->
            pick_ "Ansatt" "Employee"


{-| A row of a record the viewer may not see: the label, "Restricted" as text (a screen
reader reads it, no icon alone) and the permission that would open it, by name.
-}
restricted : Context -> String -> String -> DescriptionList.Item msg
restricted ctx label permission =
    DescriptionList.html label
        (Html.span []
            [ Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (pick ctx "Begrenset" "Restricted")
            , Html.text " "
            , Text.muted (pick ctx "Krever: " "Needs: " ++ permissionLabel ctx permission)
            ]
        )


permissionLabel : Context -> String -> String
permissionLabel ctx permission =
    case permission of
        "personal.viewAll" ->
            pick ctx "Personopplysninger: se alle" "Personal details: view all"

        "personal.viewTeam" ->
            pick ctx "Personopplysninger: se eget team" "Personal details: view team"

        "employment.viewAll" ->
            pick ctx "Ansettelse: se alle" "Employment: view all"

        "compensation.viewTeam" ->
            pick ctx "Lønn: se eget team" "Pay: view team"

        "compensation.viewAll" ->
            pick ctx "Lønn: se alle" "Pay: view all"

        "documents.manage" ->
            pick ctx "Administrere alle dokumenter" "Manage all documents"

        other ->
            other
