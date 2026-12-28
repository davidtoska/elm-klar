module Page.Ticket.ArticlePicker exposing (Msg, State, init, markdown, openMsg, update, view)

{-| "Insert article" in the reply box (key `i`): search the published articles and put a
link to the chosen one in the reply: the address a customer can open (`shareUrl`). The server
reads from the text which articles a reply links.
-}

import Api
import Api.Kb as Kb
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Route


type alias State =
    { popover : Popover.State
    , select : Select.State Int
    , text : String
    , found : Remote (List Kb.Article)
    }


type Msg
    = PopoverMsg Popover.Msg
    | SelectMsg (Select.Msg Int)
    | Got String (Result Remote.Problem (List Kb.Article))
    | Open
    | Retry


init : State
init =
    { popover = Popover.init "article-picker" |> Popover.setInitialFocus [ "article-choice" ]
    , select = Select.init "article-choice"
    , text = ""
    , found = Remote.NotAsked
    }


openMsg : Msg
openMsg =
    Open


{-| The link that goes into the reply. Brackets in a title would end the link text early.
-}
markdown : { a | shareUrl : String, title : String } -> String
markdown article =
    "[" ++ (article.title |> String.replace "[" "(" |> String.replace "]" ")") ++ "](" ++ article.shareUrl ++ ")"


fetch : Context -> String -> Cmd Msg
fetch context text =
    Api.get (Context.locale context) (Kb.articleUrl Nothing text 1 ++ "&status=published") (D.map .items Kb.articles) (Got text)


{-| The third part is the text to insert, when an article was picked; the fourth is true
when the session ended.
-}
update : Context -> Msg -> State -> { state : State, cmd : Cmd Msg, insert : Maybe String, expired : Bool }
update context msg state =
    let
        stay next cmd =
            { state = next, cmd = cmd, insert = Nothing, expired = False }
    in
    case msg of
        Open ->
            let
                ( popover, cmd ) =
                    Popover.open state.popover
            in
            started context { state | popover = popover } |> (\( next, more ) -> stay next (Cmd.batch [ Cmd.map PopoverMsg cmd, more ]))

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner state.popover

                ( next, more ) =
                    started context { state | popover = popover }
            in
            stay next (Cmd.batch [ Cmd.map PopoverMsg cmd, more ])

        SelectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner state.select

                text =
                    Select.query select

                chosen =
                    Select.value select |> Maybe.andThen (\id -> Remote.withDefault [] state.found |> List.filter (\a -> a.id == id) |> List.head)
            in
            case chosen of
                Just article ->
                    -- The focus goes to the reply, not back to the button, so the closing
                    -- command of the popover is left out.
                    { state = { state | select = Select.clear select, popover = Tuple.first (Popover.close state.popover) }
                    , cmd = Cmd.map SelectMsg cmd
                    , insert = Just (markdown article)
                    , expired = False
                    }

                Nothing ->
                    if text /= state.text then
                        stay { state | select = select, text = text, found = Remote.refresh state.found } (Cmd.batch [ Cmd.map SelectMsg cmd, fetch context text ])

                    else
                        stay { state | select = select } (Cmd.map SelectMsg cmd)

        Got text result ->
            if text /= state.text then
                stay state Cmd.none

            else
                case result of
                    Ok list ->
                        stay { state | found = Remote.Loaded list } Cmd.none

                    Err error ->
                        { state = { state | found = Remote.settle state.found (Err error) }, cmd = Cmd.none, insert = Nothing, expired = KlarApi.sessionEnded error }

        Retry ->
            stay { state | found = Remote.Loading } (fetch context state.text)


{-| The first opening asks for the articles.
-}
started : Context -> State -> ( State, Cmd Msg )
started context state =
    if Popover.isOpen state.popover && state.found == Remote.NotAsked then
        ( { state | found = Remote.Loading }, fetch context state.text )

    else
        ( state, Cmd.none )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Popover.view PopoverMsg
        [ Popover.icon Icon.book
        , Popover.title (Copy.p l "Sett inn en artikkel" "Insert an article")
        , Popover.width 360
        , Popover.alignEnd
        , Popover.trigger [ Button.settings settings ]
        , Popover.settings settings
        ]
        state.popover
        (Copy.p l "Artikkel" "Article")
        [ Select.view SelectMsg
            [ Select.label (Copy.p l "Publisert artikkel" "Published article")
            , Select.placeholder (Copy.p l "Velg en artikkel" "Choose an article")
            , Select.searchPlaceholder (Copy.p l "Søk i artikler" "Search articles")
            , Select.hint (Copy.p l "En lenke til artikkelen settes inn i svaret." "A link to the article goes into the reply.")
            , Select.serverSearch
            , Select.remote (Remote.map (List.map (\a -> Select.option a.id a.title |> Select.withDescription (String.toUpper a.locale))) state.found)
            , Select.onRetry Retry
            , Select.settings settings
            ]
            state.select
        ]
