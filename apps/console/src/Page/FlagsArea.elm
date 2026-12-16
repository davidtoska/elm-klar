module Page.FlagsArea exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| The two flag screens behind one door, so that `Pages` stays small: the list (`/flags`) and one
flag (`/flags/{key}`), each with its own model.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Flag
import Page.Flags
import Route exposing (Route)


type alias Model =
    { list : Page.Flags.Model
    , one : Page.Flag.Model
    }


type Msg
    = ListMsg Page.Flags.Msg
    | OneMsg Page.Flag.Msg


init : Model
init =
    { list = Page.Flags.init, one = Page.Flag.init }


enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case route of
        Route.Flag key ->
            let
                ( next, cmd, out ) =
                    Page.Flag.enter context key model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        _ ->
            let
                ( next, cmd, out ) =
                    Page.Flags.enter context query model.list
            in
            ( { model | list = next }, Cmd.map ListMsg cmd, out )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Flags.update context inner model.list
            in
            ( { model | list = next }, Cmd.map ListMsg cmd, out )

        OneMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Flag.update context inner model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )


{-| Unsaved targeting on the flag page.
-}
isDirty : Model -> Bool
isDirty model =
    Page.Flag.isDirty model.one


discard : Model -> Model
discard model =
    { model | one = Page.Flag.discard model.one }


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    let
        wrap toMsg page =
            { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
    in
    case route of
        Route.Flag _ ->
            wrap OneMsg (Page.Flag.view context model.one)

        _ ->
            wrap ListMsg (Page.Flags.view context model.list)


overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case route of
        Route.Flag _ ->
            List.map (Overlay.map OneMsg) (Page.Flag.overlays context model.one)

        _ ->
            List.map (Overlay.map ListMsg) (Page.Flags.overlays context model.list)
