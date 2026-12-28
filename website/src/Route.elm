module Route exposing (Route(..), fromUrl, path, title)

import Page.Gallery.Catalog as Catalog
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>))


type Route
    = Home
    | Components (Maybe String)
    | Blocks (Maybe String)
    | NotFound


fromUrl : Url -> Route
fromUrl url =
    { url | path = Maybe.withDefault "" url.fragment, query = Nothing, fragment = Nothing }
        |> Parser.parse
            (Parser.oneOf
                [ Parser.map Home Parser.top
                , Parser.map (Components Nothing) (Parser.s "components")
                , Parser.map (Just >> Components) (Parser.s "components" </> Parser.string)
                , Parser.map (Blocks Nothing) (Parser.s "blocks")
                , Parser.map (Just >> Blocks) (Parser.s "blocks" </> Parser.string)
                ]
            )
        |> Maybe.withDefault NotFound


path : Route -> String
path route =
    case route of
        Home ->
            "#/"

        Components Nothing ->
            "#/components"

        Components (Just slug) ->
            "#/components/" ++ slug

        Blocks Nothing ->
            "#/blocks"

        Blocks (Just slug) ->
            "#/blocks/" ++ slug

        NotFound ->
            "#/not-found"


title : Route -> String
title route =
    case route of
        Home ->
            "Introduction"

        Components Nothing ->
            "Component library"

        Components (Just slug) ->
            Catalog.fromSlug slug |> Maybe.map Catalog.title |> Maybe.withDefault "Page not found"

        Blocks _ ->
            "Blocks"

        NotFound ->
            "Page not found"
