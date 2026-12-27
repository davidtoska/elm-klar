// Focus that leaves because its element is taken out of the page, in a real browser. Chrome fires
// blur and focusout for that while Elm draws; when another page is drawn in the place of the
// first, that page got the message. One small page, compiled here against src/ (KLAR_SRC: another
// copy of it, to see that the cases fail there), with one component at a time:
//   replaced  another page is drawn while the component has the focus: it gets no message, also
//             when that page opens with a dialog (the page is made inert in the same draw)
//   moved     code moves the focus to another element: the component hears it as before
//   nowhere   code takes the focus away (blur()): the component settles
//   toolbar   Tab from the last control of the page, to the toolbar of the browser: it hears it
//   iframe    a press in an iframe: it hears it
//   returns   the component is off the page for a moment, and the page stays: what was typed is
//             there, and nothing is left half done
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';
import { elmBinary } from './lib/elm-compiler.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

const main = String.raw`module Main exposing (main)

import Browser
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar
import Klar.Autocomplete as Autocomplete
import Klar.CopyField as CopyField
import Klar.DataGrid as Grid
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Locale as Locale
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.PasswordInput as PasswordInput
import Klar.PinInput as PinInput
import Klar.QuantityInput as Quantity
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.ShowMore as ShowMore
import Klar.SideNav as SideNav
import Klar.Sortable as Sortable
import Klar.TagInput as TagInput
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.TimePicker as TimePicker
import Klar.Toast as Toast
import Process
import Task
import Time


type alias Model =
    { page : String
    , away : Bool
    , strays : Int
    , left : Int
    , text : String
    , password : PasswordInput.State
    , markdown : MarkdownEditor.State
    , number : NumberInput.State
    , money : MoneyInput.State
    , quantity : Quantity.State
    , masked : MaskedInput.State
    , auto : Autocomplete.State String
    , date : DatePicker.State
    , range : DateRangePicker.State
    , time : TimePicker.State
    , pin : PinInput.State
    , tags : TagInput.State
    , copy : CopyField.State
    , inline : InlineEdit.State
    , grid : Grid.State String
    , form : Form.State Int
    , sortable : Sortable.State String
    , calendar : TimeGrid.State
    , more : ShowMore.State
    , nav : SideNav.State String
    , toasts : Toast.State Act
    , book : Form.State Int
    , dialog : Modal.State
    }


{-| What the page of the component sends: a message of another type than the next page's.
-}
type Act
    = Act (Model -> ( Model, Cmd Act ))


type Msg
    = Own Act
    | Stray ()
    | LeaveSoon
    | Away Bool
    | Closed Modal.Msg
    | Ignore


type alias Row =
    { id : String, name : String }


rows : List Row
rows =
    [ { id = "a", name = "First" }, { id = "b", name = "Second" } ]


type alias Fields =
    { note : Form.Field String, name : Form.Field String }


form : Form.Form Int Fields { note : String, name : String }
form =
    Spec.define "supplier" Fields (\note name -> { note = note, name = name })
        |> Spec.step 1 (\_ -> "One")
        |> Spec.with (Spec.text "Note" |> Spec.required)
        |> Spec.step 2 (\_ -> "Two")
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rule (\name -> name /= "abc") (\_ -> "Not this name"))
        |> Spec.build


type alias BookFields =
    { due : Form.Field (Maybe Date)
    , period : Form.Field (Maybe ( Date, Date ))
    , at : Form.Field (Maybe TimePicker.Time)
    , tags : Form.Field (List String)
    , city : Form.Field (Maybe String)
    , last : Form.Field String
    }


type alias BookValues =
    { due : Maybe Date, period : Maybe ( Date, Date ), at : Maybe TimePicker.Time, tags : List String, city : Maybe String, last : Maybe String }


{-| Fields that read their text when the user leaves them, on the first of two steps.
-}
book : Form.Form Int BookFields BookValues
book =
    Spec.define "book" BookFields BookValues
        |> Spec.step 1 (\_ -> "One")
        |> Spec.with (Spec.date "Due")
        |> Spec.with (Spec.dateRange "Period")
        |> Spec.with (Spec.time "At")
        |> Spec.with (Spec.tags "Tags")
        |> Spec.with (Spec.choice Ids.string "City")
        |> Spec.step 2 (\_ -> "Two")
        |> Spec.with (Spec.text "Last")
        |> Spec.build


monday : Date
monday =
    Date.fromParts 2026 12 14 |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


main : Program String Model Msg
main =
    Browser.element
        { init =
            \query ->
                let
                    ( toasts, started ) =
                        Toast.init "field" |> Toast.push [ Toast.message "Saved", Toast.duration 1500 ]
                in
                ( { page = String.dropLeft 1 query
                  , away = False
                  , strays = 0
                  , left = 0
                  , text = ""
                  , password = PasswordInput.init "field"
                  , markdown = MarkdownEditor.init "field"
                  , number = NumberInput.init "field"
                  , money = MoneyInput.init "field" Money.nok
                  , quantity = Quantity.init "field"
                  , masked = MaskedInput.init "field" MaskedInput.iban
                  , auto = Autocomplete.init "field"
                  , date = DatePicker.init "field"
                  , range = DateRangePicker.init "field"
                  , time = TimePicker.init "field"
                  , pin = PinInput.init "field"
                  , tags = TagInput.init "field" |> TagInput.setValues [ "old" ]
                  , copy = CopyField.init "field"
                  , inline = InlineEdit.init "field" "Old"
                  , grid = Grid.init "field"
                  , form = Form.init form |> Form.set (Form.fields form).note "ok" |> Form.goTo form 2 |> Tuple.first
                  , sortable = Sortable.init "field"
                  , calendar = TimeGrid.init "field" |> TimeGrid.showDate monday
                  , more = ShowMore.init "field"
                  , nav = SideNav.init "field"
                  , toasts = toasts
                  , book = Form.init book
                  , dialog = Modal.init "dialog"
                  }
                , Cmd.map (Own << wire Toast.update .toasts (\s m -> { m | toasts = s })) started
                )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


later : Float -> msg -> Cmd msg
later ms msg =
    Process.sleep ms |> Task.perform (\_ -> msg)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Own (Act change) ->
            change model |> Tuple.mapSecond (Cmd.map Own)

        Stray _ ->
            ( { model | strays = model.strays + 1 }, Cmd.none )

        LeaveSoon ->
            ( model, later 900 (Away True) )

        Away away ->
            ( if String.contains "form-step" model.page then
                { model
                    | form =
                        Form.goTo form
                            (if away then
                                1

                             else
                                2
                            )
                            model.form
                            |> Tuple.first
                }

              else if String.contains "book-step" model.page then
                { model | book = Form.goTo book 2 model.book |> Tuple.first }

              else if String.contains "dialog" model.page then
                { model | away = away, dialog = Modal.open "" model.dialog |> Tuple.first }

              else
                { model | away = away }
            , if away && String.contains "stay" model.page then
                later 400 (Away False)

              else
                Cmd.none
            )

        Closed _ ->
            ( model, Cmd.none )

        Ignore ->
            ( model, Cmd.none )


{-| The message function of a component, from its update and where its state is.
-}
wire : (inner -> state -> ( state, Cmd inner )) -> (Model -> state) -> (state -> Model -> Model) -> inner -> Act
wire change get set inner =
    Act
        (\model ->
            let
                ( state, cmd ) =
                    change inner (get model)
            in
            ( set state model, Cmd.map (wire change get set) cmd )
        )


leaves : Act
leaves =
    Act (\model -> ( { model | left = model.left + 1 }, Cmd.none ))


typed : String -> Act
typed text =
    Act (\model -> ( { model | text = text }, Cmd.none ))


nothing : Act
nothing =
    Act (\model -> ( model, Cmd.none ))


component : Model -> Html Act
component model =
    case List.head (String.split "&" model.page) |> Maybe.withDefault "" of
        "text" ->
            TextInput.view [ TextInput.id "field", TextInput.label "Text", TextInput.value model.text, TextInput.onInput typed, TextInput.onBlur leaves ]

        "area" ->
            TextArea.view [ TextArea.id "field", TextArea.label "Area", TextArea.value model.text, TextArea.onInput typed, TextArea.onBlur leaves ]

        "password" ->
            PasswordInput.view (wire PasswordInput.update .password (\s m -> { m | password = s })) [ PasswordInput.label "Password", PasswordInput.onBlur leaves ] model.password

        "markdown" ->
            MarkdownEditor.view (wire MarkdownEditor.update .markdown (\s m -> { m | markdown = s })) [ MarkdownEditor.label "Notes", MarkdownEditor.onBlur leaves ] model.markdown

        "number" ->
            NumberInput.view (wire NumberInput.update .number (\s m -> { m | number = s })) [ NumberInput.label "Number", NumberInput.decimals 2 ] model.number

        "money" ->
            MoneyInput.view (wire MoneyInput.update .money (\s m -> { m | money = s })) [ MoneyInput.label "Money" ] model.money

        "quantity" ->
            Quantity.view (wire Quantity.update .quantity (\s m -> { m | quantity = s })) [ Quantity.label "Weight" ] { ids = Ids.string, units = [ Quantity.unit "kg" "Kilograms" "kg" ] } model.quantity

        "masked" ->
            MaskedInput.view (wire MaskedInput.update .masked (\s m -> { m | masked = s })) [ MaskedInput.label "IBAN" ] model.masked

        "auto" ->
            Autocomplete.view (wire Autocomplete.update .auto (\s m -> { m | auto = s })) [ Autocomplete.label "City", Autocomplete.options [ Select.option "oslo" "Oslo", Select.option "bergen" "Bergen" ] ] model.auto

        "date" ->
            DatePicker.view (wire DatePicker.update .date (\s m -> { m | date = s })) [ DatePicker.label "Date", DatePicker.settings norwegian ] model.date

        "range" ->
            DateRangePicker.view (wire DateRangePicker.update .range (\s m -> { m | range = s })) [ DateRangePicker.label "Period", DateRangePicker.settings norwegian ] model.range

        "time" ->
            TimePicker.view (wire TimePicker.update .time (\s m -> { m | time = s })) [ TimePicker.label "Time" ] model.time

        "pin" ->
            PinInput.view (wire PinInput.update .pin (\s m -> { m | pin = s })) [ PinInput.label "Code" ] model.pin

        "tags" ->
            TagInput.view (wire TagInput.update .tags (\s m -> { m | tags = s })) [ TagInput.label "Tags" ] model.tags

        "copy" ->
            CopyField.view (wire (CopyField.update (\_ -> Cmd.none)) .copy (\s m -> { m | copy = s })) [ CopyField.label "Key" ] "abc" model.copy

        "inline" ->
            InlineEdit.view (wire InlineEdit.update .inline (\s m -> { m | inline = s })) [ InlineEdit.ariaLabel "Title" ] model.inline

        "grid" ->
            Grid.view (wire Grid.update .grid (\s m -> { m | grid = s })) grid model.grid

        "form" ->
            let
                bound =
                    Form.bind Locale.default (wire (Form.update form) .form (\s m -> { m | form = s })) form model.form

                fields =
                    Form.fields form
            in
            Form.stepBody bound
                [ if Form.currentStep form model.form == Just 2 then
                    Form.textInput bound fields.name []

                  else
                    Form.textInput bound fields.note []
                ]

        "book" ->
            let
                bound =
                    Form.bind Locale.nb (wire (Form.update book) .book (\s m -> { m | book = s })) book model.book

                fields =
                    Form.fields book
            in
            Form.stepBody bound
                (if Form.currentStep book model.book == Just 2 then
                    [ Form.textInput bound fields.last [] ]

                 else
                    [ Form.datePicker bound fields.due []
                    , Form.dateRangePicker bound fields.period []
                    , Form.timePicker bound fields.at []
                    , Form.tagInput bound fields.tags []
                    , Form.autocomplete bound fields.city (Remote.Loaded [ Select.option "oslo" "Oslo" ]) [ Autocomplete.minChars 9 ]
                    ]
                )

        "sortable" ->
            Sortable.view (wire Sortable.update .sortable (\s m -> { m | sortable = s })) [ Sortable.ariaLabel "Order" ] model.sortable (List.map (\r -> Sortable.item Ids.string r.id r.name (Html.text r.name)) rows)

        "calendar" ->
            TimeGrid.view (wire TimeGrid.update .calendar (\s m -> { m | calendar = s }))
                [ TimeGrid.ariaLabel "Week"
                , TimeGrid.remote Ids.string (TimeGrid.visibleRange model.calendar) (Remote.Loaded [ TimeGrid.event "e" { title = "Stocktake", when = TimeGrid.AllDay { from = monday, to = monday } } [] ])
                ]
                model.calendar

        "more" ->
            ShowMore.view (wire ShowMore.update .more (\s m -> { m | more = s })) [ ShowMore.lines 2 ] model.more (List.map (\n -> Html.p [] [ Html.text (String.fromInt n) ]) (List.range 1 9))

        "nav" ->
            SideNav.view (wire SideNav.update .nav (\s m -> { m | nav = s }))
                [ SideNav.collapsed True, SideNav.entries [ SideNav.group Ids.string { key = "g", label = "Group" } [ SideNav.item Ids.string { key = "i", label = "Item", href = "#i" } ] ] ]
                model.nav

        "toast" ->
            Overlay.host { attributes = [], page = [], overlays = [ Toast.view (wire Toast.update .toasts (\s m -> { m | toasts = s })) [] model.toasts ] }

        "settle" ->
            Html.text ""

        _ ->
            Html.text ("No case " ++ model.page)


norwegian : Settings.Settings
norwegian =
    Settings.default |> Settings.withLocale Locale.nb


grid : List (Grid.Attribute String Row msg)
grid =
    [ Grid.ariaLabel "Names"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns [ Grid.text (Grid.columnId "name") { header = "Name", get = .name, set = \v r -> { r | name = v } } ]
    ]


{-| What the application reads.
-}
value : Model -> String
value model =
    case List.head (String.split "&" model.page) |> Maybe.withDefault "" of
        "number" ->
            Maybe.map String.fromFloat (NumberInput.value model.number) |> Maybe.withDefault "none"

        "money" ->
            Maybe.map Money.toDecimalString (MoneyInput.value model.money) |> Maybe.withDefault "none"

        "auto" ->
            Autocomplete.picked model.auto |> Maybe.withDefault "none"

        "date" ->
            Maybe.map Date.toIso (DatePicker.value model.date) |> Maybe.withDefault "none"

        "range" ->
            if DateRangePicker.isEditing model.range then
                "editing"

            else
                "read"

        "time" ->
            Maybe.map (\t -> String.fromInt t.hour ++ ":" ++ String.fromInt t.minute) (TimePicker.value model.time) |> Maybe.withDefault "none"

        "pin" ->
            -- the program's code is taken only when the user is not typing
            PinInput.setValue "654321" model.pin |> PinInput.value |> Maybe.withDefault "typing"

        "tags" ->
            String.join "," (TagInput.values model.tags)

        "inline" ->
            if InlineEdit.isEditing model.inline then
                "editing"

            else
                "confirmed"

        "grid" ->
            String.join "," (List.map (\c -> c.after.name) (Grid.changes grid model.grid))

        "sortable" ->
            Sortable.lifted Ids.string model.sortable |> Maybe.withDefault "none"

        "book" ->
            case Form.toValues Locale.nb book model.book of
                Ok values ->
                    String.join "|"
                        [ values.due |> Maybe.map Date.toIso |> Maybe.withDefault "no date"
                        , values.period |> Maybe.map (\( from, to ) -> Date.toIso from ++ " " ++ Date.toIso to) |> Maybe.withDefault "no period"
                        , values.at |> Maybe.map (\t -> String.fromInt t.hour ++ ":" ++ String.fromInt t.minute) |> Maybe.withDefault "no time"
                        , String.join "," values.tags
                        ]

                Err _ ->
                    "problems"

        _ ->
            String.fromInt model.left


view : Model -> Html Msg
view model =
    Html.div [ Attr.style "padding" "24px" ]
        [ Klar.stylesheetFor (Settings.withMode Theme.Light Settings.default)
        , Html.button [ Attr.id "soon", Events.onClick LeaveSoon ] [ Html.text "Leave soon" ]
        , Html.button [ Attr.id "other", Events.onClick Ignore ] [ Html.text "Other" ]
        , (if String.contains "dialog" model.page then
            \content -> Overlay.host { attributes = [], page = content, overlays = [ Modal.view Closed [] model.dialog "New" [ Html.text "Body" ] ] }

           else
            Html.fieldset [ Attr.style "border" "0" ]
          )
            [ if not model.away then
                Html.map Own (Html.section [] [ component model ])

              else if String.contains "stay" model.page then
                Html.map Own (Html.section [] [])

              else
                Html.map Stray (Html.section [] [ Html.text "The next page" ])
            ]
        , Html.p [ Attr.id "value" ] [ Html.text (value model) ]
        , Html.p [ Attr.id "strays" ] [ Html.text (String.fromInt model.strays) ]
        ]
`;

const page = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Replaced page</title></head><body><div id="app"></div>
<script src="main.js"></script><script>Elm.Main.init({ node: document.getElementById('app'), flags: location.search });</script></body></html>`;

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-replaced-page-'));
  const website = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  const elmJson = { ...website, 'source-directories': ['src', process.env.KLAR_SRC || path.join(root, 'src')], 'test-dependencies': { direct: {}, indirect: {} } };
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify(elmJson, null, 4));
  fs.writeFileSync(path.join(dir, 'src', 'Main.elm'), main);
  fs.writeFileSync(path.join(dir, 'index.html'), page);
  const result = spawnSync(elmBinary(), ['make', 'src/Main.elm', '--output=main.js'], { cwd: dir, encoding: 'utf8', windowsHide: true });
  if (result.status !== 0) { fs.rmSync(dir, { recursive: true, force: true }); throw new Error(`The fixture did not compile:\n${result.stdout}\n${result.stderr}`); }
  return dir;
}

function serve(dir) {
  const server = http.createServer((request, response) => {
    const file = new URL(request.url, 'http://localhost').pathname === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': `text/${file.endsWith('.js') ? 'javascript' : 'html'}; charset=utf-8`, 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('focus of an element that is taken out of the page', { timeout: 560000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());

  const go = async query => {
    await b.navigate(`http://127.0.0.1:${server.address().port}/?${query}`);
    await b.wait(`!!document.querySelector('style')`, 'the fixture');
    await wait(120);
  };
  const type = text => b.send('Input.insertText', { text });
  const press = selector => b.evaluate(`document.querySelector(${JSON.stringify(selector)}).focus()`);
  // a press as a person makes it: some frames between down and up
  const mouse = async (x, y, { button = 'left', hold = 60 } = {}) => {
    for (const kind of ['mousePressed', 'mouseReleased']) {
      await b.send('Input.dispatchMouseEvent', { type: kind, x, y, button, clickCount: 1 });
      if (hold) await wait(hold);
    }
  };
  const seen = `document.querySelector('#value').textContent`;
  const said = text => `document.querySelector('section').textContent.includes(${JSON.stringify(text)})`;
  const field = `document.querySelector('#field').value`;

  // enter: puts the focus in the component and changes something. left: what is true once the
  // focus has left it (a component whose value is private says so with what it draws).
  // plain: it only passes the blur on, so it hears nothing of a removal.
  const cases = [
    { name: 'text', enter: 'abc', left: `${seen} === '1'`, plain: true },
    { name: 'area', enter: 'abc', left: `${seen} === '1'`, plain: true },
    { name: 'password', enter: 'abc', left: `${seen} === '1'`, plain: true },
    { name: 'markdown', enter: 'abc', left: `${seen} === '1'`, plain: true, stays: `${field} === 'abc'` },
    { name: 'password', title: 'Caps Lock', enter: async () => { await press('#field'); await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'A', code: 'KeyA', text: 'A', windowsVirtualKeyCode: 65 }); await b.wait(`!!document.querySelector('.klar-password__caps')`, 'Caps Lock'); }, left: `!document.querySelector('.klar-password__caps')` },
    { name: 'number', enter: '1234.567', left: `${seen} === '1234.57' && ${field} === '1234.57'` },
    { name: 'money', enter: '1234.5', left: `${seen} === '1234.50' && ${field} === '1,234.50'` },
    { name: 'quantity', enter: 'abc', left: said('Must be a number') },
    { name: 'quantity', title: 'the unit', enter: async () => { await press('#field'); await type('abc'); await b.evaluate(`document.querySelector('#field-unit').focus()`); }, left: said('Must be a number') },
    { name: 'masked', enter: 'no93', left: said('An IBAN from NO has 15 characters') },
    { name: 'auto', enter: 'oslo', left: `${seen} === 'oslo' && !document.querySelector('#field-popup')` },
    { name: 'date', enter: '1.2.26', left: `${seen} === '2026-02-01' && ${field} === '01.02.2026'` },
    { name: 'range', enter: async () => { await press('#field-to'); await type('1.2.26'); }, left: `document.querySelector('#field-to').value === '01.02.2026'` },
    { name: 'time', enter: '930', left: `${seen} === '9:30' && ${field} === '09:30' && !document.querySelector('#field-popup')` },
    { name: 'pin', enter: '1', left: `${seen} === '654321'` },
    { name: 'tags', enter: 'new', left: `${seen} === 'old,new'` },
    { name: 'tags', title: 'a chip', enter: async () => { await press('#field'); await type('new'); await press('#field-tag-0'); }, left: `${seen} === 'old,new'` },
    { name: 'copy', enter: '', left: `!document.querySelector('.klar-focus-watch')` },
    { name: 'inline', enter: async () => { await b.click('section button'); await b.wait(`document.activeElement.id === 'field'`, 'the editor'); await b.evaluate(`document.activeElement.select()`); await type('New'); }, left: `${seen} === 'confirmed' && ${said('New')}` },
    { name: 'grid', enter: async () => { await b.click('.klar-data-grid__cell'); await b.key('Enter'); await b.wait(`document.activeElement.matches('.klar-data-grid__input')`, 'the text box'); await b.evaluate(`document.activeElement.select()`); await type('Changed'); }, left: `${seen} === 'Changed' && !document.querySelector('.klar-data-grid__input')` },
    { name: 'form', enter: async () => { await press('section input'); await type('abc'); }, left: said('Not this name'), plain: true },
    { name: 'sortable', enter: async () => { await press('.klar-sortable__handle'); await b.key(' '); await b.wait(`${seen} === 'a'`, 'the item held'); }, left: `${seen} === 'none'` },
    { name: 'calendar', enter: async () => { await press('#field [data-key]'); await b.key(' '); await b.wait(`!!document.querySelector('[class*="--grabbed"], [class*="--held"]')`, 'the event held'); }, left: `!document.querySelector('[class*="--grabbed"], [class*="--held"]')` },
    { name: 'more', enter: async () => { await b.wait(`!!document.querySelector('.klar-show-more__footer button')`, 'the button'); await press('.klar-show-more__footer button'); }, left: `!document.querySelector('.klar-focus-watch')` },
    { name: 'nav', enter: async () => { await press('section button'); await b.key('Enter'); await b.wait(`document.querySelector('section button').getAttribute('aria-expanded') === 'true'`, 'the flyout'); }, left: `document.querySelector('section button').getAttribute('aria-expanded') === 'false'`, plain: true },
    { name: 'book', title: 'a choice with a short text', enter: async () => { await press('#book-city'); await type('xx'); }, left: `document.querySelector('#book-city').getAttribute('aria-invalid') === 'true'`, plain: true },
    { name: 'toast', enter: async () => { await press('.klar-toast button'); }, left: `!document.querySelector('.klar-toast')` },
  ];
  const wanted = process.env.KLAR_CASE ? cases.filter(c => c.name === process.env.KLAR_CASE) : cases;
  const enter = async c => {
    if (typeof c.enter !== 'string') return c.enter();
    await press('#field');
    if (c.enter) await type(c.enter);
  };
  const title = c => c.name + (c.title ? ` (${c.title})` : '');

  for (const c of wanted) {
    await t.test(`${title(c)}: the page drawn instead gets no message`, async () => {
      await go(c.name);
      await b.evaluate(`document.querySelector('#soon').click()`);
      await enter(c);
      await b.wait(`document.body.textContent.includes('The next page')`, 'the next page');
      await wait(150);
      // Elm draws nothing for a message that comes while it draws: this click makes it draw
      await b.evaluate(`document.querySelector('#other').click()`);
      await wait(80);
      assert.equal(await b.evaluate(`document.querySelector('#strays').textContent`), '0');
      assert.deepEqual(b.errors ?? [], []);
    });

    await t.test(`${title(c)}: the next page with an open dialog gets no message`, async () => {
      await go(`${c.name}&dialog`);
      await b.evaluate(`document.querySelector('#soon').click()`);
      await enter(c);
      await b.wait(`document.body.textContent.includes('The next page') && !!document.querySelector('[inert]')`, 'the next page');
      await wait(150);
      await b.evaluate(`document.querySelector('#other').click()`);
      await wait(80);
      assert.equal(await b.evaluate(`document.querySelector('#strays').textContent`), '0');
    });

    await t.test(`${title(c)}: Tab to the toolbar of the browser is heard`, async () => {
      await go(c.name);
      await enter(c);
      await wait(60);
      for (let i = 0; i < 12 && await b.evaluate('document.hasFocus()'); i += 1) await b.key('Tab');
      assert.equal(await b.evaluate('document.hasFocus()'), false, 'the focus is in the toolbar');
      await b.wait(c.left, 'the focus gone');
    });

    await t.test(`${title(c)}: a press in an iframe is heard`, async () => {
      await go(c.name);
      await b.evaluate(`(() => { const f = document.createElement('iframe'); f.id = 'frame'; f.style.cssText = 'position:fixed;right:0;top:0;width:200px;height:100px'; document.body.append(f); })()`);
      await enter(c);
      await wait(60);
      const box = JSON.parse(await b.evaluate(`JSON.stringify(document.querySelector('#frame').getBoundingClientRect())`));
      await mouse(box.x + 40, box.y + 40);
      await b.wait(`document.activeElement.id === 'frame'`, 'the focus in the frame');
      await b.wait(c.left, 'the focus gone');
    });

    await t.test(`${title(c)}: focus that code moves to another element is heard`, async () => {
      await go(c.name);
      await enter(c);
      await wait(60);
      await b.evaluate(`document.querySelector('#other').focus()`);
      await b.wait(c.left, 'the focus gone');
    });

    await t.test(`${title(c)}: focus that code takes away settles it`, async () => {
      await go(c.name);
      await enter(c);
      await wait(60);
      await b.evaluate(`document.activeElement.blur()`);
      await b.wait(c.left, 'the field settled');
    });

    if (!c.plain || c.stays) {
      await t.test(`${title(c)}: off the page for a moment, it loses nothing and nothing sticks`, async () => {
        await go(`${c.name}&stay`);
        await b.evaluate(`document.querySelector('#soon').click()`);
        await enter(c);
        await b.wait(`document.querySelector('section').childElementCount === 0`, 'the component gone');
        await b.wait(`document.querySelector('section').childElementCount > 0`, 'the component back');
        await b.wait(c.stays ?? c.left, 'it settled');
      });
    }
  }

  if (process.env.KLAR_CASE) return;

  await t.test('form-step: the problem of a field whose step changed under it shows when the user is back', async () => {
    await go('form&form-step&stay');
    await b.evaluate(`document.querySelector('#soon').click()`);
    await press('section input');
    await type('abc');
    assert.equal(await b.evaluate(said('Not this name')), false, 'not while typing');
    await b.wait(`${said('Note')}`, 'the first step');
    await b.wait(`document.querySelector('section input').value === 'abc' && ${said('Not this name')}`, 'the problem');
  });

  for (const [name, id, text, wanted] of [
    ['a date', 'due', '1.2.26', '2026-02-01|no period|no time|'],
    ['a period', 'period-to', '1.2.26', 'no date|2026-01-31 2026-02-01|no time|'],
    ['a time', 'at', '930', 'no date|no period|9:30|'],
    ['tags', 'tags', 'new', 'no date|no period|no time|new'],
  ]) {
    await t.test(`book-step: ${name} that is typed when code changes the step is in the values`, async () => {
      await go('book&book-step');
      await b.evaluate(`document.querySelector('#soon').click()`);
      if (id === 'period-to') { await press('#book-period-from'); await type('31.1.26'); await wait(60); }
      await press(`#book-${id}`);
      await wait(60);
      await type(text);
      await b.wait(`!!document.querySelector('#book-last')`, 'the second step');
      assert.equal(await b.evaluate(seen), wanted);
    });
  }

  await t.test('text, area, password, markdown: each way out of the field is one onBlur', async () => {
    const empty = { x: 900, y: 560 };
    const ways = {
      'a press on an empty part of the page': () => mouse(empty.x, empty.y),
      'a quick press on an empty part of the page': () => mouse(empty.x, empty.y, { hold: 0 }),
      'the right button on an empty part of the page': () => mouse(empty.x, empty.y, { button: 'right' }),
      'a tap on an empty part of the page': async () => { await b.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [empty] }); await wait(60); await b.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }); },
      'a press on a button': async () => { const r = JSON.parse(await b.evaluate(`JSON.stringify(document.querySelector('#other').getBoundingClientRect())`)); await mouse(r.x + 9, r.y + 9); },
      'Shift+Tab to a button': () => b.key('Tab', 8),
      'Tab': async () => { for (let i = 0; i < 40 && await b.evaluate('document.hasFocus()'); i += 1) await b.key('Tab'); },
      'focus into an iframe by code': () => b.evaluate(`(() => { const f = document.createElement('iframe'); document.body.append(f); f.focus(); })()`),
      'code that takes the focus away': () => b.evaluate('document.activeElement.blur()'),
      'code that moves the focus': () => b.evaluate(`document.querySelector('#other').focus()`),
    };
    for (const name of ['text', 'area', 'password', 'markdown']) {
      for (const [way, go_] of Object.entries(ways)) {
        await go(name);
        await press('#field');
        await type('abc');
        await wait(60);
        await go_();
        await wait(120);
        assert.equal(await b.evaluate(seen), '1', `${name}: ${way}`);
      }
    }
  });

  await t.test('number: a field that is disabled under the focus is left, as before', async () => {
    await go('number');
    await enter({ enter: '1234.5' });
    await wait(60);
    await b.evaluate(`document.querySelector('#field').disabled = true`);
    await b.wait(`${seen} === '1234.5' && ${field} === '1234.50'`, 'the number written');
  });

  await t.test('text: a field that is disabled under the focus, or in a disabled fieldset or an inert part, sends onBlur', async () => {
    for (const how of [`document.querySelector('#field').disabled = true`, `document.querySelector('fieldset').disabled = true`, `document.querySelector('section').inert = true`]) {
      await go('text');
      await press('#field');
      await wait(40);
      const before = Number(await b.evaluate(seen));
      await b.evaluate(how);
      await b.wait(`Number(${seen}) > ${before}`, 'the blur');
    }
  });

  await t.test('text: a browser without sourceCapabilities sends every blur', async () => {
    await go('text');
    await b.evaluate(`delete window.InputDeviceCapabilities; Object.defineProperty(UIEvent.prototype, 'sourceCapabilities', { get: () => undefined }); document.querySelector('#field').focus(); document.querySelector('#field').blur()`);
    await b.wait(`${seen} === '1'`, 'the blur');
  });

  await t.test('inline: a window that loses the focus leaves the editor open', async () => {
    await go('inline');
    await cases.find(c => c.name === 'inline').enter();
    // what Chrome sends then: the element is still the active one of its page
    await b.evaluate(`document.activeElement.dispatchEvent(new FocusEvent('blur', { relatedTarget: null }))`);
    await wait(200);
    assert.equal(await b.evaluate(seen), 'editing');
  });
});
