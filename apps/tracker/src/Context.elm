module Context exposing (Context, Out(..), isCustomer, issuesTitle, leads, make)

{-| What every page gets from Main: the settings Klar's components take (language, theme,
density, zone, clock), what the signed-in person may do, the project they work in, the
server's today, and the prefix of the page's Idempotency-Keys. Main builds one per call;
a page never keeps it.
-}

import Api exposing (Session)
import Copy
import Copy.IssueForm as CopyForm
import Json.Encode as E
import Klar.Settings as Settings exposing (Settings)
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , can : String -> Bool
    , currentProject : Maybe String
    , today : String
    , keySeed : String
    , me : Int
    , leadOf : List Int
    , query : String
    , listKeys : List String
    , listReturn : String
    }


{-| What a page asks Main to do: say what was done (`Notify`) or why it was refused (`Refused`, a red
toast that is in view wherever the page is scrolled), go to an address, write the query of the list into the
address, or leave the session. `RefreshCounts` asks for the
numbers of the navigation at once, `RefusalOver` takes the red toast away after a success that says nothing itself
(`Notify` does it too), `NoticeOver` the success above the page when the page says a refusal in its own toast,
`WorkIn` makes a project the current one, `OpenIssueForm` opens the full form with what was typed.
-}
type Out
    = Notify String
    | Refused String
    | RefusalOver
    | NoticeOver
    | Go Route
    | SessionEnded
    | ReplaceQuery String
    | ReplaceAddress String
    | PushAddress String
    | RefreshViews
    | RefreshCounts
    | WorkIn String
    | OpenIssueForm E.Value


{-| A customer: the one role that edits only its own requests.
-}
isCustomer : Context -> Bool
isCustomer ctx =
    ctx.can "issue.editOwn"


{-| What the page `/issues` is called for this person, for every link that leads there.
-}
issuesTitle : Context -> String
issuesTitle ctx =
    if isCustomer ctx then
        CopyForm.myRequests (Settings.locale ctx.settings)

    else
        Copy.allIssues (Settings.locale ctx.settings)


{-| Whether the person holds one of the permissions that a lead has only in the projects they lead.
-}
leads : String -> Context -> Int -> Bool
leads permission ctx project =
    ctx.can permission && (ctx.can "project.create" || List.member project ctx.leadOf)


make : Settings -> Maybe Session -> String -> String -> Context
make settings session keySeed query =
    { settings = settings
    , can = \permission -> Maybe.map (Api.can permission) session |> Maybe.withDefault False
    , currentProject = Maybe.andThen .currentProject session
    , today = Maybe.map .today session |> Maybe.withDefault ""
    , keySeed = keySeed
    , me = Maybe.map (.user >> .id) session |> Maybe.withDefault 0
    , leadOf = Maybe.map .leadOf session |> Maybe.withDefault []
    , query = query
    , listKeys = []
    , listReturn = ""
    }
