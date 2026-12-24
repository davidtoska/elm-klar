module Klar.CardList exposing
    ( view
    , Field, field
    , Attribute, id, selection, onOpen, href, actions, onLoadMore, onRetry, settings
    )

{-| A responsive collection of records as compact cards, with labelled fields,
selection and actions that remain ordinary keyboard controls.

Use when: a product catalogue or overview needs cards that fit a narrow screen.
Do not use when: rows must be sorted, filtered or edited in columns; use `Klar.Table`.

    import Html
    import Klar.CardList as CardList
    import Klar.Ids as Ids
    import Klar.Remote as Remote

    CardList.view []
        { label = "Products"
        , items = Remote.Loaded [ { id = 1, name = "Steel bracket", sku = "BR-01" } ]
        , ids = Ids.int
        , id = .id
        , title = .name
        , fields = [ CardList.field "SKU" (Html.text << .sku) ]
        }

`selection` is controlled by the application. Selecting or clearing the loaded
cards preserves selections on other pages. A card's title is plain text by default,
a button with `onOpen` (open a drawer or panel of this page) and a link with
`href` (go to the record's own page, which the browser can open in a new tab);
actions and checkboxes are never nested in that button or link.
Records and ids must be unique within the list. Ordering and paging belong to the
application; this component never truncates the supplied records.

With `selection` or `onLoadMore` a bar above the cards says how many are loaded.
Without them the cards stand alone, and the count is there for screen readers only.

Every remote state is drawn, including empty retained data, refresh and failed
refresh with retry. Give the region a surrounding focus target and use
`Klar.focus` in its retry handler when the retry button would disappear.

@docs view


# Fields

@docs Field, field


# Attributes

@docs Attribute, id, selection, onOpen, href, actions, onLoadMore, onRetry, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Encode as Encode
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Set


{-| A labelled value in a card. The record type is your application's own type.
-}
type Field record msg
    = Field String (record -> Html msg)


{-| A field rendered as a description-list pair. Values may be text, badges or links.
-}
field : String -> (record -> Html msg) -> Field record msg
field =
    Field


{-| Optional card behaviour; later attributes win. By default cards are read only.
-}
type Attribute record id msg
    = Attribute (Config record id msg -> Config record id msg)


type Title record id msg
    = Plain
    | Open (id -> msg)
    | Follow (record -> Link.Target)


type alias Config record id msg =
    { domId : Maybe String
    , selection : Maybe ( List id, List id -> msg )
    , title : Title record id msg
    , actions : record -> List (Html msg)
    , onLoadMore : Maybe msg
    , onRetry : Maybe msg
    , locale : Locale
    , settings : Settings
    }


{-| A DOM id unique on the page and a stable focus target after retry or removal.
Absent by default. Use `Klar.focus` in the handler when its control disappears.
-}
id : String -> Attribute record id msg
id value =
    Attribute (\config -> { config | domId = Just value })


{-| Enables selection, with the selected ids and the callback receiving the new
complete selection. Clearing loaded cards keeps ids from other pages.
-}
selection : List id -> (List id -> msg) -> Attribute record id msg
selection ids toMsg =
    Attribute (\config -> { config | selection = Just ( ids, toMsg ) })


{-| Turns each title into a button that sends its record's id: for a card that opens
a drawer or a panel of the same page. To go to the record's own page use `href`,
which the browser can open in a new tab. With both, the last one wins. Absent by
default.
-}
onOpen : (id -> msg) -> Attribute record id msg
onOpen toMsg =
    Attribute (\config -> { config | title = Open toMsg })


{-| Turns each title into a link (`<a href>`) to the record's page, a `Link.Target`
made with `Link.internal` or `Link.external` ([Klar.Link](Klar-Link)), so an
address from the data cannot lead somewhere else. A real link opens in a new tab
with Ctrl or Cmd and a middle click, shows its address on hover and is announced as
a link; in a `Browser.application` a plain click reaches `onUrlRequest`. It is drawn
as `Link.view [ Link.standalone ]` draws it, in bold; a page on another site opens in
a new tab with the arrow icon and "(opens in a new tab)" for screen readers, in
the language of `settings`. With both `href` and `onOpen` the last one wins.
Absent by default.

    import Klar.CardList as CardList
    import Klar.Link as Link

    CardList.href (\product -> Link.internal ("/products/" ++ String.fromInt product.id))

-}
href : (record -> Link.Target) -> Attribute record id msg
href toTarget =
    Attribute (\config -> { config | title = Follow toTarget })


{-| Additional controls below each card's fields. Empty by default.
-}
actions : (record -> List (Html msg)) -> Attribute record id msg
actions render =
    Attribute (\config -> { config | actions = render })


{-| Shows a load-more button after the loaded cards. The application appends data.
-}
onLoadMore : msg -> Attribute record id msg
onLoadMore msg =
    Attribute (\config -> { config | onLoadMore = Just msg })


{-| Retry message for initial failures and failed refreshes. Absent by default.
-}
onRetry : msg -> Attribute record id msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The language of the built-in text (`Settings.withLocale`; English without it) and the
settings used to format the time of retained data. Defaults to `Settings.default`.
-}
settings : Settings -> Attribute record id msg
settings value =
    Attribute (\config -> { config | settings = value, locale = Settings.locale value })


{-| Draws every supplied record, keyed by its unique application id. `label`
names the region; `title` is plain text and `fields` are shown in order.
-}
view :
    List (Attribute record id msg)
    -> { label : String, items : Remote (List record), ids : Ids id, id : record -> id, title : record -> String, fields : List (Field record msg) }
    -> Html msg
view attributes data =
    let
        config =
            List.foldl (\(Attribute change) acc -> change acc)
                { domId = Nothing, selection = Nothing, title = Plain, actions = always [], onLoadMore = Nothing, onRetry = Nothing, locale = Locale.default, settings = Settings.default }
                attributes

        pick en nb =
            Locale.pick config.locale { en = en, nb = nb }

        key =
            Ids.toKey data.ids

        -- the count says something to the eye only where cards are selected or more can be
        -- loaded; elsewhere the same elements stay for screen readers, so the live
        -- region is never replaced (the last page takes `onLoadMore` away)
        hasBar =
            config.selection /= Nothing || config.onLoadMore /= Nothing

        render records =
            let
                selected =
                    config.selection |> Maybe.map (Tuple.first >> List.map key >> Set.fromList) |> Maybe.withDefault Set.empty

                loadedKeys =
                    List.map (data.id >> key) records |> Set.fromList

                allSelected =
                    Set.isEmpty (Set.diff loadedKeys selected)

                selectControl =
                    case config.selection of
                        Just ( chosen, toMsg ) ->
                            [ Html.label [ Internal.cls [ "klar-workbench__check" ] ]
                                [ Html.input
                                    [ Attr.type_ "checkbox"
                                    , Attr.checked allSelected
                                    , Attr.property "indeterminate" (Encode.bool (not allSelected && not (Set.isEmpty (Set.intersect loadedKeys selected))))
                                    , Attr.attribute "aria-checked"
                                        (if allSelected then
                                            "true"

                                         else if Set.isEmpty (Set.intersect loadedKeys selected) then
                                            "false"

                                         else
                                            "mixed"
                                        )
                                    , Events.onCheck
                                        (\checked ->
                                            toMsg
                                                (if checked then
                                                    chosen ++ (records |> List.map data.id |> List.filter (key >> (\k -> not (Set.member k selected))))

                                                 else
                                                    List.filter (key >> (\k -> not (Set.member k loadedKeys))) chosen
                                                )
                                        )
                                    ]
                                    []
                                , Html.text (pick "Select loaded cards" "Velg innlastede kort")
                                ]
                            ]

                        Nothing ->
                            []

                card record =
                    let
                        recordId =
                            data.id record

                        isSelected =
                            Set.member (key recordId) selected
                    in
                    ( key recordId
                    , Html.li [ Internal.classes [ ( "klar-card-list__card", True ), ( "klar-card-list__card--selected", isSelected ) ] ]
                        [ Html.div [ Internal.cls [ "klar-card-list__head" ] ]
                            [ case config.selection of
                                Just ( chosen, toMsg ) ->
                                    Html.label [ Internal.cls [ "klar-workbench__check" ] ]
                                        [ Html.input
                                            [ Attr.type_ "checkbox"
                                            , Attr.checked isSelected
                                            , Events.onCheck
                                                (\checked ->
                                                    toMsg
                                                        (if checked then
                                                            chosen ++ [ recordId ]

                                                         else
                                                            List.filter (key >> (/=) (key recordId)) chosen
                                                        )
                                                )
                                            ]
                                            []
                                        , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (pick "Select " "Velg " ++ data.title record) ]
                                        ]

                                Nothing ->
                                    Html.text ""
                            , case config.title of
                                Open toMsg ->
                                    Html.button [ Attr.type_ "button", Internal.cls [ "klar-workbench__title-button" ], Events.onClick (toMsg recordId) ] [ Html.text (data.title record) ]

                                Follow toTarget ->
                                    Html.strong [] [ Link.view [ Link.standalone, Link.settings config.settings ] (toTarget record) (data.title record) ]

                                Plain ->
                                    Html.strong [] [ Html.text (data.title record) ]
                            ]
                        , Html.dl [ Internal.cls [ "klar-card-list__fields" ] ]
                            (List.concatMap (\(Field label show) -> [ Html.dt [] [ Html.text label ], Html.dd [] [ show record ] ]) data.fields)
                        , Html.div [ Internal.cls [ "klar-workbench__actions" ] ] (config.actions record)
                        ]
                    )
            in
            Html.div []
                [ Html.div [ Internal.classes [ ( "klar-workbench__bar", hasBar ), ( "klar-sr-only", not hasBar ) ] ]
                    (Html.span [ Attr.attribute "role" "status" ] [ Html.text (Format.int config.locale (List.length records) ++ pick " loaded" " innlastet") ] :: selectControl)
                , Keyed.ul [ Internal.cls [ "klar-card-list__grid" ] ] (List.map card records)
                , Collection.more config.locale config.onLoadMore
                ]
    in
    Html.section [ Internal.classes [ ( "klar-card-list", True ), ( "klar-card-list--alone", not hasBar ) ], Attr.attribute "aria-label" data.label, Attr.tabindex -1, Internal.idMaybe config.domId ]
        (Collection.view { locale = config.locale, settings = config.settings, onRetry = config.onRetry, onLoadMore = config.onLoadMore }
            (pick "No records" "Ingen poster")
            data.items
            render
        )
