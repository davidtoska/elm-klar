module Route exposing (FeedMode(..), Route(..), fromUrl, href, page, title)

import Url exposing (Url)
import Url.Builder as Builder


type FeedMode
    = Global
    | Personal
    | Tag String


type Route
    = Home FeedMode Int
    | Article String
    | Editor (Maybe String)
    | Profile String Bool Int
    | Settings
    | Login
    | Register
    | NotFound


fromUrl : Url -> Route
fromUrl url =
    let
        parts =
            String.split "?" (Maybe.withDefault "/" url.fragment)

        path =
            List.head parts |> Maybe.withDefault "/" |> String.split "/" |> List.filter ((/=) "") |> List.map (\s -> Url.percentDecode s |> Maybe.withDefault s)

        query =
            List.drop 1 parts |> List.head |> Maybe.withDefault "" |> String.split "&" |> List.map (String.split "=")

        param key =
            query
                |> List.filterMap
                    (\pair ->
                        case pair of
                            [ k, value ] ->
                                if k == key then
                                    Url.percentDecode value

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )
                |> List.head

        number =
            param "page" |> Maybe.andThen String.toInt |> Maybe.withDefault 1 |> max 1
    in
    case path of
        [] ->
            Home (param "tag" |> Maybe.map Tag |> Maybe.withDefault Global) number

        [ "feed" ] ->
            Home Personal number

        [ "article", slug ] ->
            Article slug

        [ "editor" ] ->
            Editor Nothing

        [ "editor", slug ] ->
            Editor (Just slug)

        [ "profile", name ] ->
            Profile name False number

        [ "profile", name, "favorites" ] ->
            Profile name True number

        [ "settings" ] ->
            Settings

        [ "login" ] ->
            Login

        [ "register" ] ->
            Register

        _ ->
            NotFound


href : Route -> String
href route =
    let
        address segments params =
            "#" ++ Builder.absolute segments params

        paging number =
            if number > 1 then
                [ Builder.int "page" number ]

            else
                []
    in
    case route of
        Home Global number ->
            address [] (paging number)

        Home Personal number ->
            address [ "feed" ] (paging number)

        Home (Tag tag) number ->
            address [] (Builder.string "tag" tag :: paging number)

        Article slug ->
            address [ "article", slug ] []

        Editor Nothing ->
            address [ "editor" ] []

        Editor (Just slug) ->
            address [ "editor", slug ] []

        Profile name favorites number ->
            address
                ([ "profile", name ]
                    ++ (if favorites then
                            [ "favorites" ]

                        else
                            []
                       )
                )
                (paging number)

        Settings ->
            "#/settings"

        Login ->
            "#/login"

        Register ->
            "#/register"

        NotFound ->
            "#/not-found"


page : Int -> Route -> Route
page number route =
    case route of
        Home mode _ ->
            Home mode number

        Profile name favorites _ ->
            Profile name favorites number

        _ ->
            route


title : Route -> String
title route =
    case route of
        Home _ _ ->
            "A place to share what you know."

        Article _ ->
            "Article"

        Editor Nothing ->
            "Write an article"

        Editor (Just _) ->
            "Edit article"

        Profile name _ _ ->
            name

        Settings ->
            "Your settings"

        Login ->
            "Choose a demo identity"

        Register ->
            "Create a demo identity"

        NotFound ->
            "Page not found"
