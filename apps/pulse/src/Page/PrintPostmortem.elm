module Page.PrintPostmortem exposing (Model, Msg, init, update, view)

{-| `/print/postmortem/:id` (COMMON 1.19): the postmortem as a document, without the shell and in light mode:
the title, the facts, the text and the action items as a table.
-}

import Api
import Api.Postmortems as Postmortems exposing (Detail)
import Context exposing (Context, Out(..))
import Copy.Incidents as Incidents
import Copy.Postmortems as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Page.PostmortemParts as Parts
import Ui


type alias Model =
    { id : Int, detail : Remote Detail }


type Msg
    = Got (Result Remote.Problem Detail)
    | Retry
    | PrintClicked


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    ( { id = id, detail = Remote.Loading }, Postmortems.load (Settings.locale ctx.settings) id Got, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            case Api.settle model.detail result of
                ( detail, True ) ->
                    ( { model | detail = detail }, Cmd.none, [ SessionEnded ] )

                ( detail, False ) ->
                    ( { model | detail = detail }, Cmd.none, [] )

        Retry ->
            init ctx model.id

        PrintClicked ->
            ( model, Cmd.none, [ PrintPage ] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.container [ Layout.gap 4, Layout.padding 4 ]
        [ Html.div [ Attr.class "print-hide" ]
            [ Button.view [ Button.primary, Button.id "print-now", Button.onClick PrintClicked, Button.settings ctx.settings ] (Copy.print l) ]
        , Html.h1 []
            [ Html.text
                (Copy.startTitle l
                    ++ (Remote.toMaybe model.detail |> Maybe.map (\d -> " " ++ Incidents.label d.row.number ++ " " ++ d.row.title) |> Maybe.withDefault "")
                )
            ]
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "print-postmortem", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (\d -> [ facts ctx d, Markdown.view [ Markdown.settings ctx.settings ] d.body, items ctx d ])
            )
        ]


facts : Context -> Detail -> Html msg
facts ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (Copy.statusColumn l) (Copy.statusName l d.row.status)
        , DescriptionList.text (Copy.severityColumn l) (Incidents.severityName l d.row.severity)
        , DescriptionList.text (Copy.causeColumn l) (Copy.causeName l d.row.rootCause)
        , DescriptionList.text (Copy.authorColumn l) d.row.author.name
        , DescriptionList.text (Copy.publishedColumn l) (d.row.publishedAt |> Maybe.map (Ui.timeText ctx.settings) |> Maybe.withDefault "-")
        , DescriptionList.text (Copy.review l) (d.reviews |> List.filter (.decision >> (==) "approved") |> List.map (.user >> .name) |> String.join ", " |> orDash)
        ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        "-"

    else
        text


items : Context -> Detail -> Html msg
items ctx d =
    let
        l =
            Settings.locale ctx.settings

        row item =
            Html.tr [ Attr.class "print-row" ]
                (List.map (\t -> Html.td [] [ Html.text t ])
                    [ item.title, item.owner.name, Parts.dueText l item, Copy.priorityName l item.priority, Copy.itemStatusName l item.status ]
                )
    in
    Layout.stack [ Layout.gap 2 ]
        [ Html.h2 [ Attr.class "print-section" ] [ Html.text (Copy.items l) ]
        , Html.table [ Attr.id "print-items", Attr.attribute "aria-label" (Copy.items l), Attr.style "width" "100%", Attr.style "border-collapse" "collapse" ]
            [ Html.thead [] [ Html.tr [] (List.map (\t -> Html.th [ Attr.style "text-align" "left" ] [ Html.text t ]) [ Copy.itemColumn l, Copy.ownerColumn l, Copy.dueColumn l, Copy.priorityColumn l, Copy.statusColumn l ]) ]
            , Html.tbody [] (List.map row d.items)
            ]
        ]
