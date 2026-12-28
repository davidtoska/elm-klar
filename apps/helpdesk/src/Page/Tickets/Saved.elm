module Page.Tickets.Saved exposing (ViewRow, localAddress, systemName, toSavedView, viewsDecoder, writeView)

{-| A saved view as the server keeps it, and the way it becomes a `SavedViews.SavedView`.
-}

import Api
import Api.Tickets exposing (Ticket)
import Copy.Names as Names
import Dict
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Page.Tickets.Fields as Fields
import Url


{-| A saved view as the server keeps it.
-}
type alias ViewRow =
    { key : String
    , name : String
    , json : String
    , params : String
    , shared : Bool
    , mine : Bool
    , pinned : Bool
    , version : Int
    }


{-| The server's own views carry their name in the person's language.
-}
systemName : Locale -> String -> String -> String
systemName l key given =
    if List.member key Names.systemViews then
        Names.systemView l key

    else
        given


{-| An address that names a system view in the other language (a link from a colleague),
with the name this list knows.
-}
localAddress : Locale -> String -> String
localAddress l address =
    let
        known =
            List.concatMap (\key -> [ ( Names.systemView Locale.en key, key ), ( Names.systemView Locale.nb key, key ) ]) Names.systemViews |> Dict.fromList

        pair part =
            if String.startsWith "view=" part then
                String.dropLeft 5 part
                    |> String.replace "+" " "
                    |> Url.percentDecode
                    |> Maybe.andThen (\given -> Dict.get given known)
                    |> Maybe.map (\key -> "view=" ++ Url.percentEncode (Names.systemView l key))
                    |> Maybe.withDefault part

            else
                part
    in
    String.split "&" address |> List.map pair |> String.join "&"


toSavedView : Locale -> List (Rule.Field Ticket) -> ViewRow -> Maybe SavedViews.SavedView
toSavedView l fs row =
    let
        shown =
            systemName l row.key row.name

        base =
            if String.isEmpty row.json then
                Just (SavedViews.savedView shown (Fields.ruleOfParams fs row.params))

            else
                D.decodeString SavedViews.decoder row.json |> Result.toMaybe
    in
    base
        |> Maybe.map (\v -> { v | name = shown })
        |> Maybe.map (SavedViews.withKey row.key)
        |> Maybe.map
            (\v ->
                if row.shared then
                    SavedViews.asShared v

                else
                    v
            )
        |> Maybe.map
            (\v ->
                if row.mine then
                    v

                else
                    SavedViews.asLocked v
            )


viewsDecoder : D.Decoder (List ViewRow)
viewsDecoder =
    D.field "items"
        (D.list
            (D.map8 ViewRow
                (D.field "key" D.string)
                (D.field "name" D.string)
                (D.field "json" D.string)
                (D.field "params" D.string)
                (D.field "shared" D.bool)
                (D.field "mine" D.bool)
                (D.field "pinned" D.bool)
                (D.field "version" D.int)
            )
        )


{-| The write of one change to the saved views. A change of a view that is no longer in the list sends
nothing.
-}
writeView : Locale -> Remote (List ViewRow) -> List (Rule.Field Ticket) -> (KlarApi.Reply () -> msg) -> SavedViews.Change -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
writeView l viewRows fs written change state =
    let
        rows =
            Remote.withDefault [] viewRows

        body view_ row =
            E.object
                [ ( "name", E.string view_.name )
                , ( "json", E.string (E.encode 0 (SavedViews.encode view_)) )
                , ( "params", E.string (Fields.paramsOf fs view_.rule) )
                , ( "shared", E.bool view_.isShared )
                , ( "pinned", E.bool row.pinned )
                , ( "version", E.int row.version )
                ]
    in
    case change of
        SavedViews.Created view_ ->
            Api.write l { method = "POST", url = "/api/views", body = Just (body view_ { version = 1, pinned = False }) } Api.empty written state

        SavedViews.Updated view_ ->
            case view_.key |> Maybe.andThen (\k -> List.head (List.filter (\row -> row.key == k) rows)) of
                Just row ->
                    Api.write l { method = "PUT", url = "/api/views/" ++ row.key, body = Just (body view_ row) } Api.empty written state

                Nothing ->
                    ( state, Cmd.none )

        SavedViews.Deleted viewKey ->
            Api.write l { method = "DELETE", url = "/api/views/" ++ viewKey, body = Nothing } Api.empty written state
