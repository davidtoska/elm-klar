module Klar.Diff.Env exposing (Action(..), Config, Ctx, Memory, Notes, Source(..), ariaHidden, changeDomId, foldDomId, goTo, keyAt, linesScroll, mostStaticChanges, revealedBefore, rowDomId, rowStep, visibleChanges)

{-| What the parts of the diff viewer share: the settings, the messages, what the
state remembers and what each part of the view needs to know.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html
import Html.Attributes as Attr
import Klar.Diff.Texts exposing (Texts)
import Klar.Locale exposing (Locale)


{-| The messages of the viewer, which `Klar.Diff.Msg` wraps.
-}
type Action
    = Go Int String
    | Reveal String Int
    | Hide String
    | ShowMore Int Int String
    | SetSplit Bool
    | Noop


{-| What the state of the viewer remembers.
-}
type alias Memory =
    { id : String
    , split : Bool
    , current : Maybe String
    , folds : Dict String Int
    , shown : Int
    }


type alias Config =
    { ariaLabel : Maybe String
    , context : Int
    , maxChanges : Int
    , maxHeight : Maybe Int
    , wrap : Bool
    , unchangedFields : Bool
    , locale : Locale
    }


{-| What the viewer tells about how the comparison was made.
-}
type alias Notes =
    { ignoreWhitespace : Bool
    , ignoreCase : Bool
    , lineEndsDiffer : Bool
    }


type Source
    = FromJson
    | FromFields


{-| What the parts of the view need to know.
-}
type alias Ctx msg =
    { toMsg : Maybe (Action -> msg)
    , state : Memory
    , config : Config
    , t : Texts
    , changeCount : Int
    , changeKeys : Array String
    , current : Maybe Int
    , interactive : Bool
    }


{-| A run of unchanged lines is opened this many lines at a time, and a hunk draws
this many rows before the rest is hidden behind a button.
-}
rowStep : Int
rowStep =
    500


{-| A static view draws at most this many changes, and says how many it left out.
-}
mostStaticChanges : Int
mostStaticChanges =
    1000


{-| How many changes are drawn: the limit and what the user asked for, or as many as
a static view draws.
-}
visibleChanges : Ctx msg -> Int
visibleChanges ctx =
    case ctx.toMsg of
        Just _ ->
            min ctx.changeCount (max ctx.config.maxChanges ctx.state.shown)

        Nothing ->
            min ctx.changeCount mostStaticChanges


{-| Whether the table of lines is a tab stop: when it can scroll (sideways unless the
lines are wrapped, up and down with a `maxHeight`), and always in the viewer, where
`n` and `p` are pressed in it.
-}
linesScroll : Bool -> Config -> Bool
linesScroll interactive config =
    interactive || not config.wrap || config.maxHeight /= Nothing


{-| The key of the change with this index in the diff that is shown.
-}
keyAt : Ctx msg -> Int -> String
keyAt ctx index =
    Maybe.withDefault "" (Array.get index ctx.changeKeys)


{-| The message that goes to the change with this index of the diff that is shown.
-}
goTo : Ctx msg -> Int -> Action
goTo ctx index =
    Go index (keyAt ctx index)


changeDomId : String -> Int -> String
changeDomId id index =
    id ++ "-change-" ++ String.fromInt index


foldDomId : String -> String -> String
foldDomId id key =
    id ++ "-fold-" ++ key


{-| The id of a row of a run of lines that was opened or of a hunk that was cut: only
the rows where the next opening begins have one, and they are the rows `rowStep`,
`2 * rowStep` and so on.
-}
rowDomId : String -> String -> Int -> String
rowDomId id key index =
    id ++ "-row-" ++ key ++ "-" ++ String.fromInt index


{-| How many rows of a run of unchanged lines (key `f12`) or of a hunk (key `h12/14`) are
drawn before the key is opened more: none for a fold, a whole `rowStep` for a hunk.
-}
revealedBefore : String -> Dict String Int -> Int
revealedBefore key folds =
    Dict.get key folds
        |> Maybe.withDefault
            (if String.startsWith "h" key then
                rowStep

             else
                0
            )


ariaHidden : Html.Attribute msg
ariaHidden =
    Attr.attribute "aria-hidden" "true"
