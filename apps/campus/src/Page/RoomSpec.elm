module Page.RoomSpec exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , fromRoom
    , roomTypes
    )

{-| The declaration of the room form (the drawer of screen 9).
-}

import Api.Catalogue exposing (Room)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { code : Form.Field String
    , building : Form.Field String
    , floor : Form.Field (Maybe Int)
    , capacity : Form.Field (Maybe Float)
    , roomType : Form.Field (Maybe String)
    , active : Form.Field Bool
    }


type alias Values =
    { code : String
    , building : String
    , floor : Int
    , capacity : Int
    , roomType : String
    , active : Bool
    }


roomTypes : List String
roomTypes =
    [ "classroom", "lab", "gym", "music", "art", "hall" ]


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "room" Fields toValues
        |> Spec.with (Spec.text "code" |> Spec.label (say "Kode" "Code") |> Spec.required |> Spec.rules [ Validate.maxLength 12 ] |> Spec.serverKey "code")
        |> Spec.with (Spec.text "building" |> Spec.label (say "Bygg" "Building") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "building")
        |> Spec.with (Spec.choice Ids.int "floor" |> Spec.label (say "Etasje" "Floor") |> Spec.required |> Spec.serverKey "floor")
        |> Spec.with (Spec.number "capacity" |> Spec.label (say "Kapasitet" "Capacity") |> Spec.required |> Spec.whole |> Spec.range 1 1000 |> Spec.serverKey "capacity")
        |> Spec.with (Spec.choice Ids.string "roomType" |> Spec.label (say "Type" "Type") |> Spec.required |> Spec.serverKey "type")
        |> Spec.with (Spec.toggle "active" |> Spec.label (say "Aktiv" "Active") |> Spec.serverKey "active")
        |> Spec.build


toValues : String -> String -> Int -> Float -> String -> Bool -> Values
toValues code building floor capacity roomType active =
    { code = code, building = building, floor = floor, capacity = round capacity, roomType = roomType, active = active }


fields : Fields
fields =
    Form.fields form


fromRoom : Room -> Values
fromRoom r =
    { code = r.code, building = r.building, floor = r.floor, capacity = r.capacity, roomType = r.roomType, active = r.active }


fill : Room -> Form.State () -> Form.State ()
fill r state =
    state
        |> Form.set fields.code r.code
        |> Form.set fields.building r.building
        |> Form.set fields.floor (Just r.floor)
        |> Form.set fields.capacity (Just (toFloat r.capacity))
        |> Form.set fields.roomType (Just r.roomType)
        |> Form.set fields.active r.active


{-| The body of POST and PUT `/api/rooms`; `version` is the one the form was loaded at (0 on create).
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "code", Encode.string v.code )
        , ( "building", Encode.string v.building )
        , ( "floor", Encode.int v.floor )
        , ( "capacity", Encode.int v.capacity )
        , ( "type", Encode.string v.roomType )
        , ( "active", Encode.bool v.active )
        ]
