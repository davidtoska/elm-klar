module Ui exposing
    ( block
    , can
    , centered
    , count
    , day
    , expired
    , explain
    , focusFirst
    , formatAmount
    , landing
    , lang
    , month
    , monthShort
    , pick
    , restricted
    , roleLabel
    , statCard
    , statusTone
    , t
    )

{-| View helpers several pages share: texts, the words of a refusal, status tones and
the page frame of the pages that stand outside the shell.
-}

import Context exposing (Context)
import Copy.Permission as Permission
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.Api as KlarApi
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


{-| A place that can take the focus (`Klar.focus id`) when the button that was pressed goes
away with what it did, so a keyboard user goes on from there and not from the top of the page.
-}
landing : String -> List (Html msg) -> Html msg
landing id =
    Html.div [ Attr.id id, Attr.tabindex -1 ]


{-| A form that was refused takes the user to the first field that says why, which on a phone
may be scrolled out of view: the fields in the order of the page, each with its DOM id.
-}
focusFirst : msg -> List ( String, String ) -> Dict String String -> Cmd msg
focusFirst done fields errors =
    fields
        |> List.filter (\( field, _ ) -> Dict.member field errors)
        |> List.head
        |> Maybe.map (\( _, id ) -> Klar.focus id done)
        |> Maybe.withDefault Cmd.none


{-| A refusal as one line, for a notice: what the server said, else what Klar says of the kind.
-}
explain : Locale -> Remote.Problem -> String
explain locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)


{-| The body of a card from one remote answer: the skeleton, the failure with its own retry,
and the data.
-}
block : Context -> msg -> String -> Remote a -> (a -> List (Html msg)) -> List (Html msg)
block ctx retry id remote content =
    RemoteView.view [ RemoteView.id id, RemoteView.onRetry retry, RemoteView.settings ctx.settings ] remote content


{-| A 401 on any request means the session ended.
-}
expired : Result Remote.Problem a -> Bool
expired result =
    case result of
        Err problem ->
            KlarApi.sessionEnded problem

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
            , Text.muted (pick ctx "Krever: " "Needs: " ++ Permission.name (lang ctx) permission)
            ]
        )
