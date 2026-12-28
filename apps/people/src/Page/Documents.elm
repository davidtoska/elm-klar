module Page.Documents exposing (Model, Msg, init, overlays, refresh, subscriptions, update, view)

{-| Documents (screen 26, `documents.manage`): every person's papers as a `ServerList` in the
address, with a category and an expiry filter, upload to a chosen person and delete.
-}

import Api
import Api.Document as Document exposing (Document)
import Context exposing (Context, Out(..))
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.DocumentDialogs as Dialogs
import Route
import Ui
import Ui.Document as Texts


type alias Model =
    { list : ServerList.State Int Document, dialogs : Dialogs.Model }


type Msg
    = ListMsg (ServerList.Msg Document)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Document))
    | Upload
    | Download Int
    | AskDelete Document
    | DialogMsg Dialogs.Msg


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        start =
            { list = (ServerList.init "documents" []).state, dialogs = Dialogs.init ctx }
    in
    follow ctx start (ServerList.fromQueryString query start.list)


refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    let
        ( next, cmd, _ ) =
            follow ctx model (ServerList.refresh model.list)
    in
    ( next, cmd )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map DialogMsg (Dialogs.subscriptions model.dialogs)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err failure)) model.list)

        Answered request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Upload ->
            Dialogs.openUpload ctx "upload-document" { employee = Nothing, leave = Nothing } model.dialogs |> dialog model

        Download id ->
            ( model, Api.download (Document.contentPath id), [] )

        AskDelete document ->
            Dialogs.askDelete (Table.rowActionsId Ids.int document.id (ServerList.table model.list)) document model.dialogs |> dialog model

        DialogMsg inner ->
            let
                ( dialogs, cmd, out ) =
                    Dialogs.update ctx inner model.dialogs

                next =
                    { model | dialogs = dialogs }
            in
            case out of
                Dialogs.Stay ->
                    ( next, Cmd.map DialogMsg cmd, [] )

                Dialogs.Expired ->
                    ( next, Cmd.map DialogMsg cmd, [ SessionEnded ] )

                Dialogs.Changed text ->
                    let
                        ( asked, ask ) =
                            refresh ctx next
                    in
                    ( asked
                    , Cmd.batch
                        [ Cmd.map DialogMsg cmd
                        , ask
                        , if model.dialogs.doomed == Nothing then
                            Cmd.none

                          else
                            -- the row with the menu is gone
                            Cmd.map ListMsg (ServerList.focus asked.list)
                        ]
                    , if text == "" then
                        []

                      else
                        [ Notify Theme.Success text ]
                    )


dialog : Model -> ( Dialogs.Model, Cmd Dialogs.Msg ) -> ( Model, Cmd Msg, List Out )
dialog model ( dialogs, cmd ) =
    ( { model | dialogs = dialogs }, Cmd.map DialogMsg cmd, [] )


follow : Context -> Model -> ServerList.Step Int Document -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Ui.lang ctx)
        (Api.listUrl "documents" (Api.choiceParams (fieldsOf (Ui.lang ctx)) [ "category", "expiry" ] request) request)
        (D.map2 (\rows total -> { rows = rows, total = Just total }) Document.listDecoder (D.field "total" D.int))
        (Answered request)


fieldsOf : Locale -> List (Rule.Field Document)
fieldsOf lang =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }
    in
    [ Rule.bareField "category" (pick "Kategori" "Category") (Rule.choiceKind (List.map (\c -> { value = c, label = Texts.categoryLabel lang c }) Texts.categories)) |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.bareField "expiry" (pick "Utløp" "Expiry") (Rule.choiceKind [ { value = "soon", label = pick "Innen 60 dager" "Within 60 days" }, { value = "expired", label = pick "Utløpt" "Expired" } ]) |> Rule.withOperators [ Rule.Is ]
    ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map DialogMsg) (Dialogs.overlays ctx model.dialogs)


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Dokumenter" "Documents")
            , PageHeader.subtitle (t "Avtaler, kursbevis og andre papirer for alle ansatte" "Contracts, certificates and other papers of every person")
            , PageHeader.actions [ Button.view [ Button.primary, Button.id "upload-document", Button.icon Icon.upload, Button.onClick Upload, Button.settings ctx.settings ] (t "Last opp dokument" "Upload document") ]
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf lang)
            , FilterBar.settings ctx.settings
            , FilterBar.ariaLabel (t "Dokumenter" "Documents")
            ]
            model.list
        , ServerList.viewTable ListMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\d -> d.title ++ ", " ++ d.employeeName)
            , Table.columns
                [ Table.link (Table.columnId "person") (t "Person" "Person") { text = .employeeName, target = \d -> Link.internal (Route.href (Route.EmployeeDocuments d.employeeId)) } [ Table.minWidth 180 ]
                , Table.text (Table.columnId "title") (t "Tittel" "Title") .title [ Table.minWidth 190 ]
                , Table.text (Table.columnId "category") (t "Kategori" "Category") (.category >> Texts.categoryLabel lang) [ Table.width 140 ]
                , Table.text (Table.columnId "expires")
                    (t "Utløper" "Expires")
                    (\d ->
                        if d.expiresOn == "" then
                            "-"

                        else
                            C.date lang d.expiresOn
                    )
                    [ Table.cell (expiryCell ctx), Table.width 210 ]
                , Table.text (Table.columnId "size") (t "Størrelse" "Size") (.size >> Format.bytes lang) [ Table.alignRight, Table.width 110, Table.hiddenByDefault ]
                , Table.text (Table.columnId "uploaded") (t "Lastet opp" "Uploaded") (.uploadedAt >> Settings.dateTime ctx.settings) [ Table.width 170 ]
                ]
            , Table.rowActions
                (\d ->
                    [ Menu.item (t "Last ned" "Download") (Download d.id)
                    , Menu.item (t "Slett" "Delete") (AskDelete d) |> Menu.danger
                    ]
                )
            , Table.searchable
            , Table.searchPlaceholder (t "Søk etter person, tittel eller filnavn" "Search by person, title or file name")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings ctx.settings
            , Table.ariaLabel (t "Dokumenter" "Documents")
            , Table.emptyState [ EmptyState.title (t "Ingen dokumenter" "No documents"), EmptyState.description (t "Ingen dokumenter passer til søket eller filteret." "No document matches the search or the filter.") ]
            ]
            model.list
        ]


expiryCell : Context -> Document -> Html Msg
expiryCell ctx d =
    if d.expiresOn == "" then
        Html.text "-"

    else
        Layout.row [ Layout.gap 2, Layout.alignCenter ] (Html.text (C.date (Ui.lang ctx) d.expiresOn) :: Texts.expiryBadge ctx d)
