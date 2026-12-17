module Page.AdminArea exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The administration screens behind one door, so that `Pages` stays small: the outbox (of the
platform and of one organisation), staff, platform settings and the internal notes of an
organisation, each with its own model.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Outbox
import Page.PlatformSettings
import Page.Rollouts
import Page.Staff
import Page.TenantNotes
import Route exposing (Route)


type alias Model =
    { outbox : Page.Outbox.Model
    , staff : Page.Staff.Model
    , settings : Page.PlatformSettings.Model
    , notes : Page.TenantNotes.Model
    , rollouts : Page.Rollouts.Model
    }


type Msg
    = OutboxMsg Page.Outbox.Msg
    | StaffMsg Page.Staff.Msg
    | SettingsMsg Page.PlatformSettings.Msg
    | NotesMsg Page.TenantNotes.Msg
    | RolloutsMsg Page.Rollouts.Msg


init : Model
init =
    { outbox = Page.Outbox.init
    , staff = Page.Staff.init
    , settings = Page.PlatformSettings.init
    , notes = Page.TenantNotes.init
    , rollouts = Page.Rollouts.init
    }


isDirty : Model -> Bool
isDirty model =
    Page.PlatformSettings.isDirty model.settings


enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case route of
        Route.TenantOutbox id ->
            Page.Outbox.enter context (Just id) query model.outbox
                |> (\( next, cmd, out ) -> ( { model | outbox = next }, Cmd.map OutboxMsg cmd, out ))

        Route.Staff ->
            Page.Staff.enter context model.staff
                |> (\( next, cmd, out ) -> ( { model | staff = next }, Cmd.map StaffMsg cmd, out ))

        Route.PlatformSettings ->
            Page.PlatformSettings.enter context model.settings
                |> (\( next, cmd, out ) -> ( { model | settings = next }, Cmd.map SettingsMsg cmd, out ))

        Route.TenantNotes id ->
            Page.TenantNotes.enter context id model.notes
                |> (\( next, cmd, out ) -> ( { model | notes = next }, Cmd.map NotesMsg cmd, out ))

        Route.Rollouts ->
            Page.Rollouts.enter context model.rollouts
                |> (\( next, cmd, out ) -> ( { model | rollouts = next }, Cmd.map RolloutsMsg cmd, out ))

        _ ->
            Page.Outbox.enter context Nothing query model.outbox
                |> (\( next, cmd, out ) -> ( { model | outbox = next }, Cmd.map OutboxMsg cmd, out ))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        OutboxMsg inner ->
            Page.Outbox.update context inner model.outbox
                |> (\( next, cmd, out ) -> ( { model | outbox = next }, Cmd.map OutboxMsg cmd, out ))

        StaffMsg inner ->
            Page.Staff.update context inner model.staff
                |> (\( next, cmd, out ) -> ( { model | staff = next }, Cmd.map StaffMsg cmd, out ))

        SettingsMsg inner ->
            Page.PlatformSettings.update context inner model.settings
                |> (\( next, cmd, out ) -> ( { model | settings = next }, Cmd.map SettingsMsg cmd, out ))

        NotesMsg inner ->
            Page.TenantNotes.update context inner model.notes
                |> (\( next, cmd, out ) -> ( { model | notes = next }, Cmd.map NotesMsg cmd, out ))

        RolloutsMsg inner ->
            Page.Rollouts.update context inner model.rollouts
                |> (\( next, cmd, out ) -> ( { model | rollouts = next }, Cmd.map RolloutsMsg cmd, out ))


overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case route of
        Route.Staff ->
            List.map (Overlay.map StaffMsg) (Page.Staff.overlays context model.staff)

        Route.PlatformSettings ->
            []

        Route.TenantNotes _ ->
            []

        Route.Rollouts ->
            List.map (Overlay.map RolloutsMsg) (Page.Rollouts.overlays context model.rollouts)

        _ ->
            List.map (Overlay.map OutboxMsg) (Page.Outbox.overlays context model.outbox)


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    let
        wrap toMsg page =
            { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
    in
    case route of
        Route.Staff ->
            wrap StaffMsg (Page.Staff.view context model.staff)

        Route.PlatformSettings ->
            wrap SettingsMsg (Page.PlatformSettings.view context model.settings)

        Route.TenantNotes _ ->
            wrap NotesMsg (Page.TenantNotes.view context model.notes)

        Route.Rollouts ->
            wrap RolloutsMsg (Page.Rollouts.view context model.rollouts)

        _ ->
            wrap OutboxMsg (Page.Outbox.view context model.outbox)
