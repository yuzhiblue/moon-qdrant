// Tests for the client-side retrieval semantics layer. None of these need a
// Qdrant server: fusion, deduplication, tenant checks and chunking are pure
// client logic, which is exactly why they live in this package.

///|
fn hit(
  id : Int64,
  score : Double,
  source : String,
  payload : Json?,
) -> @moon-qdrant.RankedHit {
  { id, score, rrf_score: 0.0, sources: [source], payload, }
}

///|
fn doc_payload(doc_id : String, tenant_id : String) -> Json {
  Json::object({
    "doc_id": Json::string(doc_id),
    "tenant_id": Json::string(tenant_id),
  })
}

///|
fn variant_payload(doc_id : String, variant : String) -> Json {
  Json::object({
    "doc_id": Json::string(doc_id),
    "tenant_id": Json::string("acme"),
    "variant": Json::string(variant),
  })
}

///|
test "rrf_fuse sums reciprocal ranks across channels" {
  // A business key says id 1 is the same document in both channels; other
  // point ids are different documents with different business keys.
  let semantic = [
    hit(1L, 0.9, "semantic", Some(doc_payload("doc-A", "acme"))),
    hit(2L, 0.8, "semantic", Some(doc_payload("doc-B", "acme"))),
  ]
  let keyword = [
    hit(3L, 7.0, "keyword", Some(doc_payload("doc-C", "acme"))),
    hit(1L, 6.0, "keyword", Some(doc_payload("doc-A", "acme"))),
  ]
  let fused = @moon-qdrant.rrf_fuse([semantic, keyword], k=0, limit=2)
  assert_true(fused.length() == 2)
  // id 1: rank 1 in semantic, rank 2 in keyword => 1 + 1/2 = 1.5
  assert_true(fused[0].id == 1L)
  assert_true(fused[0].rrf_score > 1.49 && fused[0].rrf_score < 1.51)
  // A raw score of 7.0 in one channel cannot outrank two-channel agreement.
  assert_true(fused[1].id == 3L)
  assert_true(fused[0].sources.length() == 2)
}

///|
test "rrf_fuse breaks ties deterministically" {
  let a = [
    hit(9L, 0.5, "a", Some(doc_payload("doc-9", "acme"))),
    hit(2L, 0.5, "a", Some(doc_payload("doc-2", "acme"))),
  ]
  // Reversed order: each document is rank 1 in one channel and rank 2 in
  // the other, so both have the same RRF score and the id tie-break decides.
  let b = [
    hit(2L, 0.5, "b", Some(doc_payload("doc-2", "acme"))),
    hit(9L, 0.5, "b", Some(doc_payload("doc-9", "acme"))),
  ]
  let fused = @moon-qdrant.rrf_fuse([a, b])
  assert_true(fused[0].id == 2L)
  assert_true(fused[1].id == 9L)
}

///|
test "rrf_fuse contributes once per channel even with duplicate ids" {
  // A merged channel can contain the same id twice. Each channel may still
  // contribute only once, otherwise one duplicated list outranks genuine
  // agreement between two channels.
  let channel = [hit(1L, 0.9, "semantic", None), hit(1L, 0.8, "semantic", None)]
  let fused = @moon-qdrant.rrf_fuse([channel], k=0)
  assert_true(fused.length() == 1)
  assert_true(fused[0].rrf_score > 0.99 && fused[0].rrf_score < 1.01)
  assert_true(fused[0].sources.length() == 1)
  assert_true(fused[0].score > 0.89)
}

///|
test "rrf_fuse does not merge same-id documents from different collections" {
  let col_a = [hit(1L, 0.9, "col-a", Some(doc_payload("doc-A", "acme")))]
  let col_b = [hit(1L, 0.8, "col-b", Some(doc_payload("doc-B", "acme")))]
  let fused = @moon-qdrant.rrf_fuse([col_a, col_b], k=0)
  assert_true(fused.length() == 2)
  assert_true(fused[0].sources.length() == 1)
  assert_true(fused[1].sources.length() == 1)
  // Without a payload the id is scoped by the channel, so it is still safe.
  let bare_a = [hit(7L, 0.9, "col-a", None)]
  let bare_b = [hit(7L, 0.8, "col-b", None)]
  assert_true(@moon-qdrant.rrf_fuse([bare_a, bare_b], k=0).length() == 2)
}

///|
test "rrf_fuse orders same-id documents from different collections stably" {
  // Equal score, equal rank, equal point id: the business key is the final
  // tie-break, so the order does not depend on map iteration order.
  let a = [hit(1L, 0.5, "a", Some(doc_payload("doc-Z", "acme")))]
  let b = [hit(1L, 0.5, "b", Some(doc_payload("doc-A", "acme")))]
  let first = @moon-qdrant.rrf_fuse([a, b], k=0)
  let second = @moon-qdrant.rrf_fuse([b, a], k=0)
  assert_true(first.length() == 2)
  for i in 0..<2 {
    assert_true(first[i].rrf_score == second[i].rrf_score)
    match first[i].payload {
      Some(Object(m)) =>
        match second[i].payload {
          Some(Object(n)) => assert_true(m.get("doc_id") == n.get("doc_id"))
          _ => fail("expected a payload")
        }
      _ => fail("expected a payload")
    }
  }
}

///|
test "rrf_fuse does not mutate channels and gives the same score on reuse" {
  let a = [
    hit(1L, 0.9, "a", Some(doc_payload("doc-A", "acme"))),
    hit(2L, 0.8, "a", Some(doc_payload("doc-B", "acme"))),
  ]
  let b = [hit(1L, 0.6, "b", Some(doc_payload("doc-A", "acme")))]
  let first = @moon-qdrant.rrf_fuse([a, b], k=0)
  let second = @moon-qdrant.rrf_fuse([a, b], k=0)
  assert_true(first.length() == second.length())
  for i in 0..<first.length() {
    assert_true(first[i].id == second[i].id)
    assert_true(first[i].rrf_score == second[i].rrf_score)
    assert_true(first[i].sources.length() == second[i].sources.length())
  }
  assert_true(first[0].rrf_score > 1.99 && first[0].rrf_score < 2.01)
  assert_true(first[0].sources.length() == 2)
  assert_true(a[0].sources.length() == 1)
  assert_true(b[0].sources.length() == 1)
}

///|
test "rrf_fuse joins a document by a custom business key" {
  fn uid_hit(
    id : Int64,
    uid : String,
    source : String,
  ) -> @moon-qdrant.RankedHit {
    hit(id, 0.5, source, Some(Json::object({ "uid": Json::string(uid) })))
  }
  let fused = @moon-qdrant.rrf_fuse(
    [[uid_hit(1L, "u1", "a"), uid_hit(2L, "u2", "a")], [uid_hit(3L, "u1", "b")]],
    k=0,
    key="uid",
  )
  assert_true(fused.length() == 2)
  assert_true(fused[0].sources.length() == 2)
  assert_true(fused[0].rrf_score > 1.99 && fused[0].rrf_score < 2.01)
}

///|
test "rrf_fuse keeps the id, score and payload of the highest-scoring hit" {
  // Same business document, different point ids in two collections: the
  // fused record must carry the winning copy's id, score and payload.
  let a = [hit(1L, 0.5, "a", Some(variant_payload("doc-A", "low")))]
  let b = [hit(2L, 0.9, "b", Some(variant_payload("doc-A", "high")))]
  let fused = @moon-qdrant.rrf_fuse([a, b])
  assert_true(fused.length() == 1)
  assert_true(fused[0].id == 2L)
  assert_true(fused[0].score > 0.89)
  assert_true(fused[0].sources.length() == 2)
  match fused[0].payload {
    Some(Object(m)) =>
      match m.get("variant") {
        Some(String(v)) => assert_true(v == "high")
        _ => fail("expected a variant")
      }
    _ => fail("expected a payload")
  }
}

///|
test "dedupe_hits keeps the best copy of a business document" {
  let hits = [
    hit(1L, 0.9, "semantic", Some(doc_payload("doc-A", "acme"))),
    hit(2L, 0.95, "keyword", Some(doc_payload("doc-A", "acme"))),
    hit(3L, 0.8, "semantic", Some(doc_payload("doc-B", "acme"))),
  ]
  // It also protects callers that supply a list built outside rrf_fuse.
  let out = @moon-qdrant.dedupe_hits(hits)
  assert_true(out.length() == 2)
  assert_true(out[0].id == 2L)
  assert_true(out[1].id == 3L)
}

///|
test "tenant scope injects a filter and rejects foreign payloads" {
  let scope = @moon-qdrant.TenantScope::new("acme")
  let user = @moon-qdrant.Filter::new().must(
    @moon-qdrant.Condition::match_keyword("lang", "zh"),
  )
  let scoped = scope.filter(user=Some(user))
  let json = scoped.to_json().stringify()
  assert_true(json.contains("acme"))
  assert_true(json.contains("zh"))
  assert_true(scope.allows(Some(doc_payload("doc-A", "acme"))))
  assert_true(!scope.allows(Some(doc_payload("doc-A", "globex"))))
  assert_true(!scope.allows(None))
  let out = scope.filter_hits([
    hit(1L, 0.9, "semantic", Some(doc_payload("doc-A", "acme"))),
    hit(2L, 0.8, "semantic", Some(doc_payload("doc-B", "globex"))),
  ])
  assert_true(out.length() == 1)
  assert_true(out[0].id == 1L)
}

///|
test "tenant scope rejects an empty tenant id" {
  let empty = try {
    let _ = @moon-qdrant.TenantScope::new("")
    false
  } catch {
    _ => true
  }
  assert_true(empty)
}

///|
test "hybrid case: semantic and lexical channels fuse deterministically" {
  // Mirrors examples/rag_case against a real Qdrant: five semantic hits
  // (kb-004 appears twice) and three lexical hits for "retrieval recall".
  // The channels disagree on the top hit: fusion must not pick a single
  // channel's raw score.
  let semantic = [
    hit(1L, 1.0, "semantic", Some(doc_payload("kb-001", "acme"))),
    hit(2L, 0.9938, "semantic", Some(doc_payload("kb-002", "acme"))),
    hit(3L, 0.9844, "semantic", Some(doc_payload("kb-003", "acme"))),
    hit(4L, 0.9759, "semantic", Some(doc_payload("kb-004", "acme"))),
    hit(6L, 0.9722, "semantic", Some(doc_payload("kb-004", "acme"))),
  ]
  let lexical = [
    hit(4L, 1.0, "lexical", Some(doc_payload("kb-004", "acme"))),
    hit(6L, 1.0, "lexical", Some(doc_payload("kb-004", "acme"))),
    hit(2L, 0.5, "lexical", Some(doc_payload("kb-002", "acme"))),
  ]
  let fused = @moon-qdrant.rrf_fuse([semantic, lexical], k=60, limit=5)
  // kb-004 has two point ids (4 and 6) in both channels but one business
  // key, so fusion joins them into a single hit with two contributions.
  assert_true(fused.length() == 4)
  // kb-004: 1/64+1/61; kb-002: 1/62+1/63;
  // kb-001: 1/61; kb-003: 1/63
  assert_true(fused[0].id == 4L)
  assert_true(fused[1].id == 2L)
  assert_true(fused[2].id == 1L)
  assert_true(fused[3].id == 3L)
  assert_true(fused[0].rrf_score > 0.03201 && fused[0].rrf_score < 0.03203)
  assert_true(fused[1].rrf_score > 0.03199 && fused[1].rrf_score < 0.03201)
  assert_true(fused[0].sources.length() == 2)
  let deduped = @moon-qdrant.dedupe_hits(fused)
  assert_true(deduped.length() == 4)
  assert_true(deduped[0].id == 4L)
  assert_true(deduped[3].id == 3L)
}

///|
test "chunk_points splits writes into bounded batches" {
  let points : Array[@moon-qdrant.PointStruct] = []
  for id in 0..<5 {
    points.push(
      @moon-qdrant.PointStruct::new(
        id.to_int64(),
        [0.1, 0.2, 0.3, 0.4],
        Json::object({}),
      ),
    )
  }
  let chunks = @moon-qdrant.chunk_points(points, 2)
  assert_true(chunks.length() == 3)
  assert_true(chunks[0].length() == 2)
  assert_true(chunks[1].length() == 2)
  assert_true(chunks[2].length() == 1)
  assert_true(chunks[0][0].id == 0L)
  assert_true(chunks[2][0].id == 4L)
}
