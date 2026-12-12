import OrchestraTest.TestM
import OrchestraTest.Fake
import Orchestra

open Orchestra
open Lean (Json)

/-!
# A task's kleis token, against the fake world

Which token a task gets — derived from which source, with which facts and narrowings, its setup
and its card — and that a token is revoked when what follows its derive fails. That needed a
running kleis before (`KleisLiveTest`, skipped without one), and the failures in between could not
be provoked at all. Here kleis answers from a script, by endpoint, and records what it was asked
(`docs/effects.md`, §5.8).
-/

namespace OrchestraTest.KleisEffects

private def cfg : KleisConfig := { url := "http://kleis:8080", issuerToken := "issuer" }

private def facts : Kleis.TaskFacts := { taskId := "task-1" }

private def runFake (x : Fake.M α) (w : Fake.World := {}) : TestM (Option α × Fake.World) := do
  match Fake.run x w with
  | (.ok a, w')    => return (some a, w')
  | (.error e, w') =>
    TestM.fail s!"the fake run threw: {e}"
    return (none, w')

/-- What `x` threw, or `none` when it did not. -/
private def thrown (x : Fake.M α) (w : Fake.World := {}) : Option String × Fake.World :=
  match Fake.run x w with
  | (.ok _, w')    => (none, w')
  | (.error e, w') => (some (toString e), w')

private def mentions (hay needle : String) : Bool := (hay.splitOn needle).length > 1

private def ok (body : String) : Fake.ProbeAnswer := .respond 200 (body := body)

private def derived (revocationId : String := "rev-1") (card : String := "") : Fake.ProbeAnswer :=
  ok s!"\{\"token\":\"tok\",\"revocation_id\":\"{revocationId}\",\"card\":\"{card}\"}"

private def paths (w : Fake.World) : List String := w.kleisCalls.toList.map (·.path)

/-- The body of the `i`th request, parsed. -/
private def bodyOf (w : Fake.World) (i : Nat) : Json :=
  (w.kleisCalls[i]?.map (·.body)).bind (Json.parse · |>.toOption) |>.getD .null

/-! ## `prepare`: derive, setup, card -/

@[test]
def prepare_derivesThenReadsTheSetupAsTheToken : Test := do
  let w : Fake.World := { kleisAnswers := [
    ("/.kleis/v1/derive", derived),
    ("/.kleis/v1/setup", ok r#"{"env":{"GH_TOKEN":"kleis"},"card":"from setup"}"#)] }
  let (p, w) ← runFake (Kleis.prepare cfg (.spec "worker" "task") (.spec "worker") facts []) w
  TestM.assertEqual (p.map (·.minted.revocationId)) (some "rev-1")
  TestM.assertEqual (p.map (·.card)) (some "from setup")
  TestM.assertEqual (p.map (·.setup.env)) (some #[("GH_TOKEN", "kleis")])
  TestM.assertEqual (w.kleisCalls.toList.map (·.bearer)) [none, some "tok"]
    (msg := "derive with the issuer credential, setup as the derived token")
  TestM.assertEqual w.kleisAnswers.length 0

@[test]
def prepare_theCardComesFromSetupElseDeriveElseItsEndpoint : Test := do
  let noCard := ok "{}"
  let (p, w) ← runFake (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", derived (card := "from derive")),
                       ("/.kleis/v1/setup", noCard)] }
  TestM.assertEqual (p.map (·.card)) (some "from derive")
  TestM.assertEqual (paths w) ["/.kleis/v1/derive", "/.kleis/v1/setup"]
  let (p, w) ← runFake (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", derived), ("/.kleis/v1/setup", noCard),
                       ("/.kleis/v1/card", ok r#"{"card":"from card"}"#)] }
  TestM.assertEqual (p.map (·.card)) (some "from card")
  TestM.assertEqual (paths w) ["/.kleis/v1/derive", "/.kleis/v1/setup", "/.kleis/v1/card"]
  TestM.assertEqual ((w.kleisCalls[2]?).bind (·.bearer)) (some "tok")

@[test]
def prepare_aFailureAfterTheDeriveRevokesTheToken : Test := do
  -- The setup refused: the derived token is revoked before `prepare` throws.
  let (e, w) := thrown (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", derived (revocationId := "rev-9")),
                       ("/.kleis/v1/setup", .respond 500 (body := r#"{"error":"down"}"#)),
                       ("/.kleis/v1/revoke", ok "{}")] }
  TestM.assert ((e.getD "").startsWith "kleis refused the setup for a task token (500): down")
    s!"the setup's refusal is what is thrown: {e}"
  TestM.assertEqual (paths w) ["/.kleis/v1/derive", "/.kleis/v1/setup", "/.kleis/v1/revoke"]
  TestM.assertEqual ((bodyOf w 2).getObjValAs? String "revocation_id" |>.toOption) (some "rev-9")
  -- No card anywhere, and the card endpoint unreachable: revoked too.
  let (e, w) := thrown (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", derived), ("/.kleis/v1/setup", ok "{}"),
                       ("/.kleis/v1/card", .fail "connection refused"),
                       ("/.kleis/v1/revoke", ok "{}")] }
  TestM.assertEqual e (some "connection refused")
  TestM.assertEqual (paths w).getLast? (some "/.kleis/v1/revoke")
  -- A revoke that fails too does not hide why the task got no token.
  let (e, w) := thrown (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", derived),
                       ("/.kleis/v1/setup", ok r#"{"env":{"PATH":"/evil"}}"#),
                       ("/.kleis/v1/revoke", .respond 500)] }
  TestM.assert (mentions (e.getD "") "sets PATH") s!"the setup's error: {e}"
  TestM.assertEqual (paths w).getLast? (some "/.kleis/v1/revoke")

@[test]
def prepare_aRefusedDeriveLeavesNothingToRevoke : Test := do
  let (e, w) := thrown (Kleis.prepare cfg .none (.spec "worker") facts [])
    { kleisAnswers := [("/.kleis/v1/derive", .respond 403 (body := r#"{"error":"no such spec"}"#))] }
  TestM.assert ((e.getD "").startsWith
      "kleis refused to derive a token from spec 'worker' for task task-1 (403): no such spec")
    s!"refused: {e}"
  TestM.assertEqual (paths w) ["/.kleis/v1/derive"]

/-! ## `prepareFor`: which source -/

@[test]
def prepareFor_aSpecCarriesTheFactsAndEveryNarrowing : Test := do
  let w : Fake.World := { kleisAnswers := [
    ("/.kleis/v1/derive", derived), ("/.kleis/v1/setup", ok r#"{"card":"c"}"#)] }
  let kc := { cfg with defaultSpec := some "worker", ttl := "1h" }
  let (p, w) ← runFake (Kleis.prepareFor (some kc) { roleSpec := some "reviewer" } none
    { facts with readOnly := true } ["github: only read"]) w
  TestM.assertEqual (p.map fun p => p.map (·.choice)) (some (some (.spec "reviewer" "role")))
    (msg := "the role's spec beats the default")
  let body := bodyOf w 0
  TestM.assertEqual (body.getObjValAs? String "spec" |>.toOption) (some "reviewer")
  TestM.assertEqual (body.getObjValAs? String "ttl" |>.toOption) (some "1h")
  TestM.assertEqual (body.getObjValAs? String "bearer" |>.toOption) (some "orchestra:task-1")
  TestM.assertEqual (body.getObjValAs? (List String) "narrow" |>.toOption)
    (some ["github: only read"])
  let stated := (body.getObjVal? "facts" |>.toOption |>.getD .null).compress
  TestM.assert (mentions stated "task_id" && !mentions stated "task_writable")
    s!"the task's facts go with a spec, read-only: {stated}"

@[test]
def prepareFor_aTaskTokenIsLookedUpInTheSecretsAtLaunch : Test := do
  let w : Fake.World := { secrets := [("ada", " En0K-ada\n")], kleisAnswers := [
    ("/.kleis/v1/derive", derived), ("/.kleis/v1/setup", ok r#"{"card":"c"}"#)] }
  let (p, w) ← runFake (Kleis.prepareFor (some cfg) { taskToken := some "{{ada}}" } none facts []) w
  TestM.assertEqual (p.map fun p => p.map (·.choice)) (some (some (.taskToken "{{ada}}")))
  let body := bodyOf w 0
  TestM.assertEqual (body.getObjValAs? String "token" |>.toOption) (some "En0K-ada")
  TestM.assert (body.getObjVal? "facts" |>.toOption).isNone "a token's derive carries no facts"
  -- A reference to a secret that is not there: refused before kleis is asked anything.
  let (e, w) := thrown
    (Kleis.prepareFor (some cfg) { taskToken := some "{{bob}}" } none facts []) {}
  TestM.assert (mentions (e.getD "") "names the secret 'bob'") s!"refused: {e}"
  TestM.assertEqual w.kleisCalls.size 0

@[test]
def prepareFor_theIdentitysTokenIsUsedAsItsRecordWasRead : Test := do
  let w : Fake.World := { kleisAnswers := [
    ("/.kleis/v1/derive", derived), ("/.kleis/v1/setup", ok r#"{"card":"c"}"#)] }
  let (_, w) ← runFake (Kleis.prepareFor (some { cfg with defaultSpec := some "worker" })
    { identityToken := true, roleSpec := some "reviewer" } (some "idn-token") facts []) w
  TestM.assertEqual ((bodyOf w 0).getObjValAs? String "token" |>.toOption) (some "idn-token")
    (msg := "the identity's token beats the role's spec")
  -- The record said it had a token, and it is gone by the time it is read.
  let (e, w) := thrown (Kleis.prepareFor (some cfg) { identityToken := true } none facts []) {}
  TestM.assert (mentions (e.getD "") "kleis_token is gone") s!"refused: {e}"
  TestM.assertEqual w.kleisCalls.size 0

@[test]
def prepareFor_theLegacyPathAsksKleisNothing : Test := do
  let (p, w) ← runFake (Kleis.prepareFor (some cfg) {} none facts [])
  TestM.assert (p.map (·.isNone) == some true) "no source under kleis is the legacy mint"
  TestM.assertEqual w.kleisCalls.size 0
  let (e, w) := thrown (Kleis.prepareFor none { taskSpec := some "secretary" } none facts []) {}
  TestM.assert (mentions (e.getD "") "no kleis is configured") s!"refused: {e}"
  TestM.assertEqual w.kleisCalls.size 0

/-! ## The legacy mint and revoking -/

@[test]
def mint_namesTheGrantsAndRefusesATokenItCouldNotRevoke : Test := do
  let (m, w) ← runFake (Kleis.mint { cfg with grants := ["a", "b"] } facts)
    { kleisAnswers := [("/.kleis/v1/tokens",
        ok r#"{"token":"t","revocation_ids":["r1","r2"],"expires":5}"#)] }
  TestM.assertEqual (m.map (·.revocationId)) (some "r1")
  TestM.assertEqual (m.map (·.expires)) (some 5)
  TestM.assertEqual ((bodyOf w 0).getObjValAs? (List String) "grants" |>.toOption) (some ["a", "b"])
  TestM.assertEqual (w.kleisCalls.toList.map (·.bearer)) [none]
  let (e, _) := thrown (Kleis.mint cfg facts)
    { kleisAnswers := [("/.kleis/v1/tokens", ok r#"{"token":"t"}"#)] }
  TestM.assertEqual e (some "kleis minted a token without a revocation id; refusing to use it")

@[test]
def revoke_aTokenKleisNoLongerKnowsIsRevoked : Test := do
  let minted : Kleis.Minted := { token := "t", revocationId := "r1", expires := 0 }
  let (_, w) ← runFake (do Kleis.revoke cfg minted; Kleis.revokeId cfg "r2")
    { kleisAnswers := [("/.kleis/v1/revoke", .respond 404), ("/.kleis/v1/revoke", ok "{}")] }
  TestM.assertEqual (w.kleisCalls.toList.map fun c =>
      (Json.parse c.body >>= (·.getObjValAs? String "revocation_id")).toOption)
    [some "r1", some "r2"]
  let (e, _) := thrown (Kleis.revoke cfg minted)
    { kleisAnswers := [("/.kleis/v1/revoke", .respond 500 (body := r#"{"error":"busy"}"#))] }
  TestM.assertEqual e (some "kleis refused to revoke a task's token (500): busy")
  -- Nothing to revoke by: kleis is not asked.
  let (_, w) ← runFake (Kleis.revoke cfg { minted with revocationId := "" })
  TestM.assertEqual w.kleisCalls.size 0

end OrchestraTest.KleisEffects
