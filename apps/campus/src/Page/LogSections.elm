module Page.LogSections exposing (lookup, search)

{-| The requests behind the section filter of the absence log: a search by name or course code
(the select is `serverSearch`) and the name of the one section the address names.
-}

import Context exposing (Context)
import Json.Decode as Decode
import Klar.Remote as Remote
import Klar.Select as Select
import Ui
import Url.Builder


{-| Up to eight sections of the current term whose name or course matches `typed`.
-}
search : Context -> String -> (Result Remote.Problem (List (Select.Option Int)) -> msg) -> Cmd msg
search context typed toMsg =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "sections" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "sort" "name", Url.Builder.string "q" typed ])
        (Decode.field "items" (Decode.list option))
        toMsg


{-| The option of one section by id, so the select shows its name when the address has `section=`.
-}
lookup : Context -> Int -> (Result Remote.Problem (Select.Option Int) -> msg) -> Cmd msg
lookup context id toMsg =
    Ui.get context.settings (Url.Builder.absolute [ "api", "sections", String.fromInt id ] []) option toMsg


option : Decode.Decoder (Select.Option Int)
option =
    Decode.map2 Select.option (Decode.field "id" Decode.int) (Decode.field "name" Decode.string)
