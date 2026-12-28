module BellTest exposing (suite)

{-| The words of a notification. The server keeps a kind and the parts of the sentence (server/notifications.go,
`notify`), and the reader's language makes the sentence here.
-}

import Bell
import Dict
import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Popover as Popover
import Klar.Remote as Remote
import Klar.Settings as Settings
import Route
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


note : String -> List ( String, String ) -> String -> Int -> KlarApi.Notification
note kind params entity id =
    { id = 1, at = Time.millisToPosix 0, kind = kind, params = Dict.fromList params, entity = entity, entityId = id, unread = True }


{-| Title and body in English and in Norwegian, and the address it leads to.
-}
told : KlarApi.Notification -> { en : ( String, String ), nb : ( String, String ), opens : Maybe String }
told notification =
    let
        words locale =
            Bell.wording locale notification
    in
    { en = ( (words Locale.en).title, (words Locale.en).body )
    , nb = ( (words Locale.nb).title, (words Locale.nb).body )
    , opens = Maybe.map Route.href (words Locale.en).route
    }


step : Bell.Msg -> Bell.Model -> Bell.Model
step msg model =
    case Bell.update Settings.default msg model of
        ( next, _, _ ) ->
            next


loaded : Bell.Model
loaded =
    Bell.init (KlarApi.keys "seed")
        |> step (Bell.GotInbox (Ok { items = [ note "gradesSubmitted" [] "gradeApprovals" 0 ], unread = 1 }))


{-| After a dismissal the server refused.
-}
failed : Bell.Model
failed =
    let
        asked =
            step (Bell.Dismiss 1) loaded

        request =
            KlarApi.dismiss [ 1 ] loaded.keys |> Tuple.second
    in
    step (Bell.Marked (request.read (KlarApi.Answered 503 """{"message":"Closed for the night."}"""))) asked


suite : Test
suite =
    describe "Bell"
        [ test "a promotion from the waiting list opens the section" <|
            \_ ->
                told (note "waitingListPromotion" [ ( "student", "Emma Haugen" ), ( "section", "Chemistry 11-1" ) ] "section" 7)
                    |> Expect.equal
                        { en = ( "Promoted: Emma Haugen", "Emma Haugen moved from the waiting list of Chemistry 11-1." )
                        , nb = ( "Fikk plass: Emma Haugen", "Emma Haugen flyttet opp fra ventelisten i Chemistry 11-1." )
                        , opens = Just "/sections/7"
                        }
        , test "submitted grades open the approvals" <|
            \_ ->
                told (note "gradesSubmitted" [ ( "section", "Chemistry 11-1" ) ] "gradeApprovals" 0)
                    |> Expect.equal
                        { en = ( "Grades submitted: Chemistry 11-1", "Chemistry 11-1 is waiting for approval." )
                        , nb = ( "Karakterer levert: Chemistry 11-1", "Chemistry 11-1 venter på godkjenning." )
                        , opens = Just "/grades/approvals"
                        }
        , test "returned grades say what the office wrote, and open the gradebook" <|
            \_ ->
                told (note "gradesReturned" [ ( "section", "Chemistry 11-1" ), ( "note", "Lab 2 is missing." ) ] "gradebook" 7)
                    |> Expect.equal
                        { en = ( "Grades returned: Chemistry 11-1", "Lab 2 is missing." )
                        , nb = ( "Karakterer sendt tilbake: Chemistry 11-1", "Lab 2 is missing." )
                        , opens = Just "/gradebook/7"
                        }
        , test "a missing register writes the day as the reader does" <|
            \_ ->
                told (note "registerMissing" [ ( "section", "Chemistry 11-1" ), ( "date", "2026-12-14" ) ] "lesson" 9)
                    |> Expect.equal
                        { en = ( "Register missing: Chemistry 11-1", "The register of Chemistry 11-1 on 2026-12-14 has not been taken." )
                        , nb = ( "Fraværsliste mangler: Chemistry 11-1", "Fraværslisten for Chemistry 11-1 den 14.12.2026 er ikke ført." )
                        , opens = Just "/attendance/lessons/9"
                        }
        , test "a cover opens the lesson" <|
            \_ ->
                told (note "coverAssigned" [ ( "section", "Chemistry 11-1" ), ( "date", "2026-12-14" ) ] "lesson" 9)
                    |> Expect.equal
                        { en = ( "Cover: Chemistry 11-1", "You cover Chemistry 11-1 on 2026-12-14." )
                        , nb = ( "Vikartime: Chemistry 11-1", "Du er vikar i Chemistry 11-1 den 14.12.2026." )
                        , opens = Just "/attendance/lessons/9"
                        }
        , test "a payment writes the sum as the reader does" <|
            \_ ->
                told (note "paymentReceived" [ ( "number", "2026-1042" ), ( "sum", "1000.00 NOK" ) ] "invoice" 5)
                    |> Expect.equal
                        { en = ( "Payment received: 2026-1042", "Payment of NOK\u{00A0}1,000.00 on 2026-1042" )
                        , nb = ( "Betaling mottatt: 2026-1042", "Betaling på 1\u{00A0}000,00\u{00A0}NOK for 2026-1042" )
                        , opens = Just "/fees/invoices/5"
                        }
        , test "a sum below zero, and one that is no amount" <|
            \_ ->
                [ "-1234.05 NOK", "a lot" ]
                    |> List.map (\text -> (told (note "paymentReceived" [ ( "number", "1" ), ( "sum", text ) ] "invoice" 5)).en |> Tuple.second)
                    |> Expect.equal [ "Payment of −NOK\u{00A0}1,234.05 on 1", "Payment of a lot on 1" ]
        , test "a row from before the parts were kept shows its own text and opens its own address" <|
            \_ ->
                [ "/sections/7", "/no/such/page", "" ]
                    |> List.map (\link -> told (note "gradesReturned" [ ( "title", "Returned: X" ), ( "body", "An old text." ), ( "link", link ) ] "" 0))
                    |> Expect.equal
                        [ { en = ( "Returned: X", "An old text." ), nb = ( "Returned: X", "An old text." ), opens = Just "/sections/7" }
                        , { en = ( "Returned: X", "An old text." ), nb = ( "Returned: X", "An old text." ), opens = Nothing }
                        , { en = ( "Returned: X", "An old text." ), nb = ( "Returned: X", "An old text." ), opens = Nothing }
                        ]
        , test "a mark that failed leaves the inbox as it was, which is no failed read, and is told until the next one" <|
            \_ ->
                let
                    next =
                        step (Bell.Read [ 1 ]) failed
                in
                ( [ failed.inbox == loaded.inbox, next.inbox == loaded.inbox ]
                , List.map (\model -> ( model.inboxAsked, model.markFailed /= Nothing )) [ loaded, failed, next ]
                )
                    |> Expect.equal ( [ True, True ], [ ( 0, False ), ( 0, True ), ( 1, False ) ] )
        , test "a failed mark says in the bell that nothing was changed" <|
            \_ ->
                { failed | popover = Tuple.first (Popover.toggle failed.popover) }
                    |> Bell.view Settings.default
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The notifications were not changed", Selector.text "Closed for the night." ]
        , test "a mark with no answer is uncertain until the inbox is read well; a refusal stays" <|
            \_ ->
                let
                    after answer =
                        KlarApi.dismiss [ 1 ] loaded.keys
                            |> (\( _, request ) -> step (Bell.Marked (request.read answer)) (step (Bell.Dismiss 1) loaded))

                    texts model =
                        Bell.view Settings.default { model | popover = Tuple.first (Popover.toggle model.popover) } |> Query.fromHtml

                    readAgain model =
                        step (Bell.GotInbox (Ok { items = [], unread = 0 })) { model | inboxAsked = 1 }
                in
                Expect.all
                    [ \_ -> after KlarApi.NoAnswer |> texts |> Query.has [ Selector.text "It is not certain that the notifications were changed" ]
                    , \_ -> after KlarApi.TimedOut |> texts |> Query.has [ Selector.text "It is not certain that the notifications were changed" ]
                    , \_ -> (after KlarApi.NoAnswer |> readAgain).markFailed |> Expect.equal Nothing
                    , \_ -> failed |> readAgain |> texts |> Query.has [ Selector.text "The notifications were not changed" ]
                    ]
                    ()
        , test "a kind this build does not know leads nowhere" <|
            \_ -> (told (note "somethingNew" [] "" 0)).opens |> Expect.equal Nothing
        ]
