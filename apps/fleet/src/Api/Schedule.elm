module Api.Schedule exposing
    ( Confirmed
    , Copied
    , Cover
    , Shift
    , confirmedDecoder
    , copiedDecoder
    , shiftDecoder
    , shiftsDecoder
    , shiftsUrl
    , weekDecoder
    )

{-| What the shift schedule (plan screen 16) asks the server for: the shifts of a depot over some
days and the answer of "Confirm shifts". Times are Unix milliseconds.
-}

import Json.Decode as D exposing (Decoder)


type alias Shift =
    { id : Int
    , driverId : Int
    , driverName : String
    , depotId : Int
    , vehicleId : Maybe Int
    , plate : String
    , startsAt : Int
    , endsAt : Int
    , kind : String
    , status : String
    , breakMin : Int
    , note : String
    , routeCode : String
    , version : Int
    }


type alias Confirmed =
    { confirmed : Int, skipped : List ( Int, String ) }


shiftDecoder : Decoder Shift
shiftDecoder =
    D.map8
        (\id driverId driverName depotId vehicleId plate startsAt endsAt ->
            \kind status breakMin note routeCode version ->
                Shift id driverId driverName depotId vehicleId plate startsAt endsAt kind status breakMin note routeCode version
        )
        (D.field "id" D.int)
        (D.field "driverId" D.int)
        (D.field "driverName" D.string)
        (D.field "depotId" D.int)
        (D.field "vehicleId" (D.nullable D.int))
        (D.field "plate" D.string)
        (D.field "startsAt" D.int)
        (D.field "endsAt" D.int)
        |> D.andThen
            (\partial ->
                D.map6 partial
                    (D.field "kind" D.string)
                    (D.field "status" D.string)
                    (D.field "breakMin" D.int)
                    (D.field "note" D.string)
                    (D.field "routeCode" D.string)
                    (D.field "version" D.int)
            )


shiftsDecoder : Decoder (List Shift)
shiftsDecoder =
    D.field "items" (D.list shiftDecoder)


shiftsUrl : Int -> String -> String -> String
shiftsUrl depot from to =
    "/api/shifts?depot=" ++ String.fromInt depot ++ "&from=" ++ from ++ "&to=" ++ to


{-| A day of the week view: the shifts that start, the routes planned, and the routes whose driver has
a shift that day.
-}
type alias Cover =
    { day : String, shifts : Int, routes : Int, covered : Int }


weekDecoder : Decoder ( List Shift, List Cover )
weekDecoder =
    D.map2 Tuple.pair
        shiftsDecoder
        (D.field "cover" (D.list (D.map4 Cover (D.field "day" D.string) (D.field "shifts" D.int) (D.field "routes" D.int) (D.field "covered" D.int))))


{-| The answer of "Copy last week": how many shifts were made, and the ones a rule stopped.
-}
type alias Copied =
    { created : Int, skipped : List { driverName : String, day : String, reason : String } }


copiedDecoder : Decoder Copied
copiedDecoder =
    D.map2 Copied
        (D.field "created" D.int)
        (D.field "skipped"
            (D.list
                (D.map3 (\name day reason -> { driverName = name, day = day, reason = reason })
                    (D.field "driverName" D.string)
                    (D.field "day" D.string)
                    (D.field "reason" D.string)
                )
            )
        )


confirmedDecoder : Decoder Confirmed
confirmedDecoder =
    D.map2 Confirmed
        (D.field "confirmed" D.int)
        (D.field "skipped" (D.list (D.map2 Tuple.pair (D.field "id" D.int) (D.field "reason" D.string))))
