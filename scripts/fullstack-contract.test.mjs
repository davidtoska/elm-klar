#!/usr/bin/env node
// Cross-language Go <-> Elm fullstack contract test.
//
// 1. Runs klar-go's TestExportContractPayloads against a real SQLite-backed klar.App
//    to capture live HTTP JSON payloads (session, 422 Problem, 409 Conflict with Current,
//    Entity detail, Page, Changes feed, Notifications, and ResourceContract).
// 2. Compiles an Elm Platform.worker importing Klar.Api and Klar.Entity and executes it
//    in Node with the live Go JSON payloads via flags, verifying every single payload
//    decodes cleanly and that Elm's Entity contract matches Go's ResourceSpec.Contract().
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-contract-'));
const payloadsFile = path.join(work, 'payloads.json');

try {
  // 1. Export live HTTP payloads from klar-go
  const goRun = spawnSync('go', ['test', '-run', '^TestExportContractPayloads$', '-count=1', '.'], {
    cwd: path.join(root, 'klar-go'),
    env: { ...process.env, KLAR_EXPORT_CONTRACT: payloadsFile },
    encoding: 'utf8',
  });
  if (goRun.status !== 0) {
    console.error(goRun.stdout + goRun.stderr);
    process.exit(1);
  }
  const payloads = JSON.parse(fs.readFileSync(payloadsFile, 'utf8'));

  // 2. Compile Elm contract checker against Klar.Api and Klar.Entity
  fs.mkdirSync(path.join(work, 'src'), { recursive: true });
  fs.writeFileSync(
    path.join(work, 'elm.json'),
    JSON.stringify(
      {
        type: 'application',
        'source-directories': ['src', path.join(root, 'src').split(path.sep).join('/')],
        'elm-version': '0.19.3',
        dependencies: {
          direct: {
            'elm/browser': '1.0.2',
            'elm/core': '1.0.5',
            'elm/file': '1.0.5',
            'elm/html': '1.0.1',
            'elm/http': '2.0.0',
            'elm/json': '1.1.4',
            'elm/time': '1.0.0',
            'elm/url': '1.0.0',
          },
          indirect: {
            'elm/bytes': '1.0.8',
            'elm/virtual-dom': '1.0.5',
          },
        },
        'test-dependencies': { direct: {}, indirect: {} },
      },
      null,
      4,
    ),
  );

  fs.writeFileSync(
    path.join(work, 'src', 'Main.elm'),
    `port module Main exposing (main)

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as Api
import Klar.Entity as Entity exposing (Entity, Field)
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Remote as Remote


port report : Encode.Value -> Cmd msg


type alias Flags =
    { session : String
    , validation422 : String
    , detail : String
    , conflict409 : String
    , page : String
    , changes : String
    , notifications : String
    , contract : String
    }


type alias CustomerFields =
    { name : String
    , notes : Maybe String
    , creditLimit : Money.Money
    , active : Bool
    , status : String
    }


nameField : Field CustomerFields String
nameField =
    Entity.text "name" .name
        |> Entity.required
        |> Entity.maxLength 120
        |> Entity.sortable
        |> Entity.searchable


notesField : Field CustomerFields (Maybe String)
notesField =
    Entity.optionalText "notes" .notes
        |> Entity.detailOnly


creditLimitField : Field CustomerFields Money.Money
creditLimitField =
    Entity.money "creditLimit" .creditLimit
        |> Entity.readOnly
        |> Entity.sortable


activeField : Field CustomerFields Bool
activeField =
    Entity.bool "active" .active
        |> Entity.filterable


statusField : Field CustomerFields String
statusField =
    Entity.choice "status" [ "draft", "active", "closed" ] .status
        |> Entity.filterable


customerDecoder : Decode.Decoder (Entity CustomerFields)
customerDecoder =
    Decode.succeed CustomerFields
        |> Entity.decode nameField
        |> Entity.decode notesField
        |> Entity.decode creditLimitField
        |> Entity.decode activeField
        |> Entity.decode statusField
        |> Entity.decoder


rowDecoder : Decode.Decoder (Entity { name : String, active : Bool, status : String })
rowDecoder =
    Decode.map3 (\\n a s -> { name = n, active = a, status = s })
        (Decode.field "name" Decode.string)
        (Decode.field "active" Decode.bool)
        (Decode.field "status" Decode.string)
        |> Entity.decoder


check : Flags -> List ( String, Result String String )
check flags =
    let
        sessionRes =
            Decode.decodeString (Api.sessionDecoder (Decode.field "name" Decode.string)) flags.session
                |> Result.mapError Decode.errorToString
                |> Result.andThen
                    (\\s ->
                        if s.user == "Ada" && Api.can "customer.write" s && not (Api.can "nope" s) then
                            Ok "session ok"

                        else
                            Err "session permissions mismatch"
                    )

        valProblem =
            Api.problemFromStatus 422 flags.validation422

        valRes =
            case Api.toSubmissionError valProblem of
                Submission.Rejected errs ->
                    if List.length errs >= 2 && Api.isValidation valProblem && not (String.isEmpty (Api.errorMessage Locale.en valProblem)) then
                        Ok ("422 rejected " ++ String.fromInt (List.length errs) ++ " fields")

                    else
                        Err "expected >=2 field errors"

                Submission.Failed _ ->
                    Err "expected Submission.Rejected for 422"

        detailRes =
            Decode.decodeString customerDecoder flags.detail
                |> Result.mapError Decode.errorToString
                |> Result.andThen
                    (\\c ->
                        if Entity.id c == 1 && Entity.version c == 1 && c.fields.name == "Nordic Supply AS" && c.fields.notes == Just "Priority" then
                            Ok "detail ok"

                        else
                            Err "detail mismatch"
                    )

        conflictProblem =
            Api.problemFromStatus 409 flags.conflict409

        conflictRes =
            case Api.conflictCurrent customerDecoder conflictProblem of
                Just current ->
                    if Entity.version current == 2 && current.fields.name == "Nordic Supply ASA" && Api.isConflict conflictProblem then
                        Ok "409 conflict current ok"

                    else
                        Err ("unexpected conflict current: v=" ++ String.fromInt (Entity.version current))

                Nothing ->
                    Err ("failed to extract conflict current from: " ++ flags.conflict409)

        pageRes =
            Decode.decodeString (Api.pageDecoder rowDecoder) flags.page
                |> Result.mapError Decode.errorToString
                |> Result.andThen
                    (\\p ->
                        let
                            ans =
                                Api.toServerListAnswer p
                        in
                        if p.total == 1 && List.length ans.rows == 1 then
                            Ok "page ok"

                        else
                            Err "page count mismatch"
                    )

        changesRes =
            Decode.decodeString (Api.changesDecoder Api.changeEventDecoder) flags.changes
                |> Result.mapError Decode.errorToString
                |> Result.andThen
                    (\\ch ->
                        if ch.cursor >= 2 && List.length ch.items >= 2 then
                            Ok "changes ok"

                        else
                            Err "changes empty"
                    )

        notifRes =
            Decode.decodeString Api.notificationsDecoder flags.notifications
                |> Result.mapError Decode.errorToString
                |> Result.andThen
                    (\\box ->
                        if List.length box.items >= 1 && box.unreadCount >= 1 then
                            Ok "notifications ok"

                        else
                            Err "notifications empty"
                    )

        elmContractJson =
            Entity.encodeContract "customers"
                [ Entity.contract nameField
                , Entity.contract notesField
                , Entity.contract creditLimitField
                , Entity.contract activeField
                , Entity.contract statusField
                ]
                |> Encode.encode 0
    in
    [ ( "session", sessionRes )
    , ( "validation422", valRes )
    , ( "detail", detailRes )
    , ( "conflict409", conflictRes )
    , ( "page", pageRes )
    , ( "changes", changesRes )
    , ( "notifications", notifRes )
    , ( "elmContract", Ok elmContractJson )
    ]


main : Program Flags () ()
main =
    Platform.worker
        { init =
            \\flags ->
                let
                    results =
                        check flags
                            |> List.map
                                (\\( k, res ) ->
                                    ( k
                                    , case res of
                                        Ok msg ->
                                            Encode.object [ ( "ok", Encode.bool True ), ( "value", Encode.string msg ) ]

                                        Err msg ->
                                            Encode.object [ ( "ok", Encode.bool False ), ( "error", Encode.string msg ) ]
                                    )
                                )
                            |> Encode.object
                in
                ( (), report results )
        , update = \\_ m -> ( m, Cmd.none )
        , subscriptions = \\_ -> Sub.none
        }
`,
  );

  const elmBin = path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? 'elm.cmd' : 'elm');
  const outJs = path.join(work, 'worker.js');
  const compile = spawnSync(elmBin, ['make', 'src/Main.elm', '--output=' + outJs], {
    cwd: work,
    encoding: 'utf8',
  });
  if (compile.status !== 0) {
    console.error(compile.stdout + compile.stderr);
    process.exit(1);
  }

  // 3. Execute Elm worker in Node and verify all checks + Go/Elm contract parity
  const require = createRequire(import.meta.url);
  const { Elm } = require(outJs);
  const result = await new Promise((resolve, reject) => {
    const app = Elm.Main.init({ flags: payloads });
    app.ports.report.subscribe(resolve);
    setTimeout(() => reject(new Error('Elm contract worker timed out')), 5000);
  });

  for (const [name, outcome] of Object.entries(result)) {
    assert.equal(outcome.ok, true, `${name} failed: ${outcome.error}`);
  }

  // Compare Go's ResourceSpec.Contract() with Elm's Entity.encodeContract field-for-field
  const goContract = JSON.parse(payloads.contract);
  const elmContract = JSON.parse(result.elmContract.value);
  assert.equal(goContract.table, elmContract.name, 'resource table/name parity');
  assert.equal(goContract.fields.length, elmContract.fields.length, 'field count parity');
  for (let i = 0; i < goContract.fields.length; i++) {
    const gf = goContract.fields[i];
    const ef = elmContract.fields[i];
    assert.equal(gf.jsonName, ef.name, `field[${i}] jsonName parity`);
    assert.equal(
      ef.type === gf.type || (ef.type === 'choice' && gf.type === 'string') || (ef.type === 'date' && gf.type === 'string'),
      true,
      `${ef.name} type parity (go=${gf.type}, elm=${ef.type})`,
    );
    assert.equal(Boolean(gf.required), Boolean(ef.required), `${ef.name} required parity`);
    assert.equal(Boolean(gf.readOnly), Boolean(ef.readOnly), `${ef.name} readOnly parity`);
    assert.equal(Boolean(gf.detailOnly), Boolean(ef.detailOnly), `${ef.name} detailOnly parity`);
    assert.equal(Boolean(gf.sortable), Boolean(ef.sortable), `${ef.name} sortable parity`);
    assert.equal(Boolean(gf.searchable), Boolean(ef.searchable), `${ef.name} searchable parity`);
    assert.equal(Boolean(gf.filterable), Boolean(ef.filterable), `${ef.name} filterable parity`);
    assert.equal(gf.min ?? null, ef.minLength ?? null, `${ef.name} min/minLength parity`);
    assert.equal(gf.max ?? null, ef.maxLength ?? null, `${ef.name} max/maxLength parity`);
    assert.equal(Boolean(gf.email), Boolean(ef.email), `${ef.name} email parity`);
    assert.deepEqual(gf.enum || [], ef.enum || [], `${ef.name} enum parity`);
  }

  console.log('Fullstack Go <-> Elm contract: ok (session, 422, detail, 409 conflict, page, changes, notifications, and 5-field ResourceContract parity verified)');
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
