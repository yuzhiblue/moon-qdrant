// Blackbox tests run against the package's public API.
// Run `moon test` to execute and `moon test --update` to refresh snapshots.

///|
/// Read a field from a JSON object, if present.
fn field(json : Json, key : String) -> Json? {
  match json {
    Object(members) => members.get(key)
    _ => None
  }
}

///|
/// Unit tests for the pure-logic parts of moon-qdrant: type models and
/// JSON conversion. Transport-level behavior is covered by integration
/// tests against a real Qdrant server (see README).

///|
test "distance wire conversion round-trips" {
  inspect(@moon-qdrant.Distance::Cosine.to_wire(), content="Cosine")
  inspect(@moon-qdrant.Distance::Euclid.to_wire(), content="Euclid")
  inspect(@moon-qdrant.Distance::Dot.to_wire(), content="Dot")
  match @moon-qdrant.Distance::from_wire("Cosine") {
    Some(Cosine) => ()
    _ => fail("expected Cosine")
  }
  match @moon-qdrant.Distance::from_wire("Euclid") {
    Some(Euclid) => ()
    _ => fail("expected Euclid")
  }
  match @moon-qdrant.Distance::from_wire("unknown") {
    None => ()
    _ => fail("expected None for unknown distance")
  }
}

///|
test "vector params serialize to the qdrant wire shape" {
  let json = @moon-qdrant.VectorParams::new(4, @moon-qdrant.Distance::Cosine).to_json()
  match field(json, "size") {
    Some(Number(n, ..)) => assert_true(n == 4.0)
    _ => fail("expected numeric size")
  }
  match field(json, "distance") {
    Some(String(s)) => assert_true(s == "Cosine")
    _ => fail("expected distance string")
  }
}

///|
test "collection config nests vectors" {
  let json = @moon-qdrant.CollectionConfig::new(
    @moon-qdrant.VectorParams::new(128, @moon-qdrant.Distance::Dot),
  ).to_json()
  let vectors = field(json, "vectors")
  match field(vectors.unwrap_or(Json::null()), "size") {
    Some(Number(n, ..)) => assert_true(n == 128.0)
    _ => fail("expected nested numeric size")
  }
  match field(vectors.unwrap_or(Json::null()), "distance") {
    Some(String(s)) => assert_true(s == "Dot")
    _ => fail("expected nested distance string")
  }
}

///|
test "point struct serializes id, vector and payload" {
  let json = @moon-qdrant.PointStruct::new(42, [1.0, 2.0, 3.0], {
    "tag": "demo",
  }).to_json()
  match field(json, "id") {
    Some(Number(n, ..)) => assert_true(n == 42.0)
    _ => fail("expected numeric id")
  }
  match field(json, "vector") {
    Some(Array(arr)) => {
      assert_true(arr.length() == 3)
      match arr[0] {
        Number(n, ..) => assert_true(n == 1.0)
        _ => fail("expected numeric vector element")
      }
      match arr[2] {
        Number(n, ..) => assert_true(n == 3.0)
        _ => fail("expected numeric vector element")
      }
    }
    _ => fail("expected vector array")
  }
  match field(field(json, "payload").unwrap_or(Json::null()), "tag") {
    Some(String(s)) => assert_true(s == "demo")
    _ => fail("expected payload tag")
  }
}

///|
test "vector_json keeps named vectors intact" {
  let named : Map[String, Array[Double]] = Map([])
  named["text"] = [0.1, 0.2, 0.3, 0.4]
  named["image"] = [1.0, 2.0, 3.0]
  let p = @moon-qdrant.PointStruct::new_named(7, named, { "tag": "x" })
  match p.vector_json() {
    Object(members) => {
      assert_true(members.length() == 2)
      match members.get("text") {
        Some(Array(arr)) => assert_true(arr.length() == 4)
        _ => fail("expected text vector array")
      }
      match members.get("image") {
        Some(Array(arr)) => assert_true(arr.length() == 3)
        _ => fail("expected image vector array")
      }
    }
    _ => fail("expected named vector object")
  }
  let dense = @moon-qdrant.PointStruct::new(7, [1.0, 2.0], {})
  match dense.vector_json() {
    Array(arr) => assert_true(arr.length() == 2)
    _ => fail("expected dense vector array")
  }
}

///|
test "collection list parses the standard qdrant response" {
  let json : Json = {
    "result": { "collections": [{ "name": "alice" }, { "name": "bob" }] },
    "status": "ok",
  }
  match @moon-qdrant.CollectionList::from_json(json) {
    Some(list) => {
      assert_true(list.names.length() == 2)
      assert_true(list.names[0] == "alice")
      assert_true(list.names[1] == "bob")
    }
    None => fail("expected a collection list")
  }
}

///|
test "vector params parse from a collection config fragment" {
  let json : Json = { "size": 128, "distance": "Dot" }
  match @moon-qdrant.VectorParams::from_json(json) {
    Some(vp) => {
      assert_true(vp.size == 128)
      assert_true(vp.distance.to_wire() == "Dot")
    }
    None => fail("expected vector params")
  }
}

///|
test "collection info parses the standard qdrant response" {
  let json : Json = {
    "result": {
      "status": "green",
      "points_count": 5,
      "config": { "params": { "vectors": { "size": 4, "distance": "Cosine" } } },
    },
    "status": "ok",
    "time": 0.001,
  }
  match @moon-qdrant.CollectionInfo::from_json(json) {
    Some(info) => {
      assert_true(info.status == "green")
      match info.points_count {
        Some(n) => assert_true(n == 5)
        None => fail("expected points count")
      }
      match info.vectors {
        Some(vp) => {
          assert_true(vp.size == 4)
          assert_true(vp.distance.to_wire() == "Cosine")
        }
        None => fail("expected vectors config")
      }
    }
    None => fail("expected collection info")
  }
}

///|
test "collection info tolerates a missing points count" {
  let json : Json = {
    "result": {
      "status": "grey",
      "config": { "params": { "vectors": { "size": 4, "distance": "Euclid" } } },
    },
    "status": "ok",
  }
  match @moon-qdrant.CollectionInfo::from_json(json) {
    Some(info) => {
      assert_true(info.status == "grey")
      assert_true(info.points_count is None)
      match info.vectors {
        Some(vp) => assert_true(vp.distance.to_wire() == "Euclid")
        None => fail("expected vectors config")
      }
    }
    None => fail("expected collection info")
  }
}

///|
test "collection info parses named vector configs and exact counts" {
  // A named-vector collection reports vectors as {name: {size, distance}}.
  // points_count is u64 on the wire and can exceed Int32.
  let json : Json = {
    "result": {
      "status": "green",
      "points_count": 5000000000,
      "config": {
        "params": {
          "vectors": {
            "text": { "size": 4, "distance": "Cosine" },
            "image": { "size": 8, "distance": "Dot" },
          },
        },
      },
    },
    "status": "ok",
  }
  match @moon-qdrant.CollectionInfo::from_json(json) {
    Some(info) => {
      match info.points_count {
        Some(n) => assert_true(n == 5000000000L)
        None => fail("expected points count")
      }
      assert_true(info.vectors is None)
      match info.named_vectors {
        Some(map) => {
          assert_true(map.length() == 2)
          match map.get("text") {
            Some(vp) => assert_true(vp.size == 4)
            None => fail("expected text vector config")
          }
          match map.get("image") {
            Some(vp) => assert_true(vp.distance.to_wire() == "Dot")
            None => fail("expected image vector config")
          }
        }
        None => fail("expected named vectors config")
      }
    }
    None => fail("expected collection info")
  }
}

///|
test "point struct parses the point read response" {
  let json : Json = {
    "id": 7,
    "vector": [0.5, 1.5, 2.5],
    "payload": { "tag": "demo" },
  }
  match @moon-qdrant.PointStruct::from_json(json) {
    Some(point) => {
      assert_true(point.id == 7)
      assert_true(point.vector.length() == 3)
      assert_true(point.vector[1] == 1.5)
      match field(point.payload, "tag") {
        Some(String(s)) => assert_true(s == "demo")
        _ => fail("expected payload tag")
      }
    }
    None => fail("expected a point struct")
  }
}

///|
test "point struct round-trips through json" {
  let point = @moon-qdrant.PointStruct::new(3, [1.0, 2.0], { "tag": "x" })
  match @moon-qdrant.PointStruct::from_json(point.to_json()) {
    Some(parsed) => {
      assert_true(parsed.id == 3)
      assert_true(parsed.vector.length() == 2)
      assert_true(parsed.vector[0] == 1.0)
    }
    None => fail("expected a point struct")
  }
}

///|
test "point struct round-trips a large id beyond Int32" {
  // Qdrant point ids are u64; ids beyond 2^31 must survive the round trip
  // exactly (this used to be truncated by the Int32 id type).
  let big = 3000000000L
  let point = @moon-qdrant.PointStruct::new(big, [1.0, 2.0], {})
  let json = point.to_json()
  match @moon-qdrant.PointStruct::from_json(json) {
    Some(parsed) => assert_true(parsed.id == big)
    None => fail("expected a point struct")
  }
  // and a server-style response with the textual repr
  let server_json : Json = {
    "id": exact_num("3000000000"),
    "vector": [1.0, 2.0],
    "payload": {},
  }
  match @moon-qdrant.PointStruct::from_json(server_json) {
    Some(parsed) => assert_true(parsed.id == big)
    None => fail("expected a point struct")
  }
}

///|
test "scored point parses a search hit" {
  let json : Json = {
    "id": 1,
    "version": 0,
    "score": 0.99,
    "payload": { "tag": "alpha" },
  }
  match @moon-qdrant.ScoredPoint::from_json(json) {
    Some(hit) => {
      assert_true(hit.id == 1)
      assert_true(hit.score == 0.99)
      match hit.payload {
        Some(p) =>
          match field(p, "tag") {
            Some(String(s)) => assert_true(s == "alpha")
            _ => fail("expected payload tag")
          }
        None => fail("expected a payload")
      }
    }
    None => fail("expected a scored point")
  }
}

///|
test "scored point parses a large id beyond Int32" {
  let big = 3000000000L
  let json : Json = {
    "id": exact_num("3000000000"),
    "score": 0.99,
    "payload": {},
  }
  match @moon-qdrant.ScoredPoint::from_json(json) {
    Some(hit) => assert_true(hit.id == big)
    None => fail("expected a scored point")
  }
}

///|
test "search result parses the standard qdrant response" {
  let json : Json = {
    "result": [
      { "id": 1, "version": 0, "score": 0.99, "payload": { "tag": "alpha" } },
      { "id": 2, "version": 0, "score": 0.50, "payload": null },
    ],
    "status": "ok",
    "time": 0.001,
  }
  match @moon-qdrant.parse_search_result(json) {
    Some(hits) => {
      assert_true(hits.length() == 2)
      assert_true(hits[0].id == 1)
      assert_true(hits[0].score == 0.99)
      assert_true(hits[1].id == 2)
      match hits[1].payload {
        Some(Null) => ()
        _ => fail("expected a null payload")
      }
    }
    None => fail("expected a search result")
  }
}

///|
test "filter serializes must/should/must_not clause groups" {
  let filter = @moon-qdrant.Filter::new()
    .must(@moon-qdrant.Condition::match_keyword("tag", "alpha"))
    .must(@moon-qdrant.Condition::match_value("active", Json::boolean(true)))
    .must_not(@moon-qdrant.Condition::is_null("deprecated"))
  let json = filter.to_json()
  match field(json, "must") {
    Some(Array(musts)) => assert_true(musts.length() == 2)
    _ => fail("expected must array")
  }
  match field(json, "should") {
    None => ()
    _ => fail("expected no should group")
  }
  match field(json, "must_not") {
    Some(Array(nots)) => assert_true(nots.length() == 1)
    _ => fail("expected must_not array")
  }
}

///|
test "range condition omits null bounds" {
  let c = @moon-qdrant.Condition::range("age", gte=Some(18.0), lt=Some(65.0))
  let json = c.to_json()
  match field(json, "range") {
    Some(rng) => {
      match field(rng, "gte") {
        Some(Number(n, ..)) => assert_true(n == 18.0)
        _ => fail("expected gte")
      }
      match field(rng, "lte") {
        None => ()
        _ => fail("lte should be omitted")
      }
      match field(rng, "lt") {
        Some(Number(n, ..)) => assert_true(n == 65.0)
        _ => fail("expected lt")
      }
    }
    _ => fail("expected range object")
  }
}

///|
test "match values serializes to an any array" {
  let values : Array[Json] = [Json::string("a"), Json::string("b")]
  let c = @moon-qdrant.Condition::match_values("tag", values)
  let json = c.to_json()
  match field(json, "match") {
    Some(m) =>
      match field(m, "any") {
        Some(Array(arr)) => assert_true(arr.length() == 2)
        _ => fail("expected any array")
      }
    _ => fail("expected match object")
  }
}

///|
test "empty filter serializes to an empty object" {
  let json = @moon-qdrant.Filter::new().to_json()
  match json {
    Object(members) => assert_true(members.is_empty())
    _ => fail("expected an object")
  }
}

///|
test "scroll result parses points and next page offset" {
  let json : Json = {
    "points": [
      { "id": 1, "vector": [0.1, 0.2], "payload": { "tag": "a" } },
      { "id": 2, "vector": [0.3, 0.4], "payload": {} },
    ],
    "next_page_offset": 5,
  }
  match @moon-qdrant.ScrollResult::from_json(json) {
    Some(page) => {
      assert_true(page.points.length() == 2)
      assert_true(page.points[0].id == 1)
      assert_true(page.points[1].vector[1] == 0.4)
      match page.next_page_offset {
        Some(5) => ()
        _ => fail("expected next_page_offset = 5")
      }
    }
    None => fail("expected a scroll result")
  }
}

///|
test "scroll result treats missing next_page_offset as None" {
  let json : Json = {
    "points": [{ "id": 9, "vector": [0.5, 0.6], "payload": {} }],
  }
  match @moon-qdrant.ScrollResult::from_json(json) {
    Some(page) => {
      assert_true(page.points.length() == 1)
      match page.next_page_offset {
        None => ()
        _ => fail("expected no next page offset on the last page")
      }
    }
    None => fail("expected a scroll result")
  }
}

///|
test "count result parses the point count" {
  let json : Json = { "count": 42 }
  match @moon-qdrant.parse_count_result(json) {
    Some(42) => ()
    _ => fail("expected count = 42")
  }
}

///|
test "count result rejects a missing count field" {
  let json : Json = { "status": "ok" }
  match @moon-qdrant.parse_count_result(json) {
    None => ()
    _ => fail("expected None when count is missing")
  }
}

///|
test "retrieve result parses multiple points" {
  let json : Json = {
    "result": [
      { "id": 1, "vector": [0.1, 0.2], "payload": {} },
      { "id": 2, "vector": [0.3, 0.4], "payload": { "k": "v" } },
    ],
    "status": "ok",
  }
  match @moon-qdrant.parse_retrieve_result(json) {
    Some(points) => {
      assert_true(points.length() == 2)
      assert_true(points[0].id == 1)
      assert_true(points[1].id == 2)
    }
    None => fail("expected retrieved points")
  }
}

///|
test "retrieve result accepts an empty result array" {
  let json : Json = { "result": [] }
  match @moon-qdrant.parse_retrieve_result(json) {
    Some(points) => assert_true(points.is_empty())
    None => fail("expected an empty array")
  }
}

///|
test "aliases response parses alias entries" {
  let json : Json = {
    "result": {
      "aliases": [
        { "alias_name": "prod", "collection_name": "demo" },
        { "alias_name": "beta", "collection_name": "demo-v2" },
      ],
    },
    "status": "ok",
  }
  match @moon-qdrant.parse_aliases(json) {
    Some(aliases) => {
      assert_true(aliases.length() == 2)
      assert_true(aliases[0].alias_name == "prod")
      assert_true(aliases[1].collection_name == "demo-v2")
    }
    None => fail("expected aliases")
  }
}

///|
test "aliases response accepts an empty alias list" {
  let json : Json = { "result": { "aliases": [] } }
  match @moon-qdrant.parse_aliases(json) {
    Some(aliases) => assert_true(aliases.is_empty())
    None => fail("expected an empty alias list")
  }
}

///|
test "@moon-qdrant.join_url keeps a single slash between base and path" {
  assert_true(
    @moon-qdrant.join_url("http://localhost:6333", "/collections") ==
    "http://localhost:6333/collections",
  )
  // note: @moon-qdrant.join_url does not dedupe a trailing slash on the base;
  // QdrantClient::new already strips it, so this double-slash case never
  // reaches it in practice.
  assert_true(
    @moon-qdrant.join_url("http://localhost:6333/", "/collections") ==
    "http://localhost:6333//collections",
  )
}

///|
test "scroll request body omits filter and offset when not given" {
  let body = @moon-qdrant.scroll_request_body(10, None, None, true, true)
  match body {
    Object(members) => {
      assert_true(members.length() == 3)
      match members.get("filter") {
        None => ()
        _ => fail("filter should be omitted")
      }
      match members.get("offset") {
        None => ()
        _ => fail("offset should be omitted")
      }
    }
    _ => fail("expected an object")
  }
}

///|
test "scroll request body includes filter and offset when given" {
  let filter = @moon-qdrant.Filter::new().must(
    @moon-qdrant.Condition::match_keyword("tag", "alpha"),
  )
  let body = @moon-qdrant.scroll_request_body(
    5,
    Some(filter),
    Some(12),
    true,
    true,
  )
  match body {
    Object(members) => {
      match members.get("filter") {
        Some(_) => ()
        None => fail("expected filter")
      }
      match members.get("offset") {
        Some(Number(n, ..)) => assert_true(n == 12.0)
        _ => fail("expected offset = 12")
      }
    }
    _ => fail("expected an object")
  }
}

///|
test "count request body toggles exact and includes optional filter" {
  let body = @moon-qdrant.count_request_body(None, true)
  match body {
    Object(members) => {
      match members.get("exact") {
        Some(_) => ()
        None => fail("expected exact = true")
      }
      match members.get("filter") {
        None => ()
        _ => fail("filter should be omitted")
      }
    }
    _ => fail("expected an object")
  }
  let filter = @moon-qdrant.Filter::new().must(
    @moon-qdrant.Condition::is_empty("deprecated"),
  )
  let with_filter = @moon-qdrant.count_request_body(Some(filter), false)
  match with_filter {
    Object(members) =>
      match members.get("filter") {
        Some(_) => ()
        None => fail("expected filter when provided")
      }
    _ => fail("expected an object")
  }
}

///|
test "collection config with named vectors serializes a keyed map" {
  let named : Map[String, @moon-qdrant.VectorParams] = Map([])
  named["text"] = @moon-qdrant.VectorParams::new(
    4,
    @moon-qdrant.Distance::Cosine,
  )
  named["image"] = @moon-qdrant.VectorParams::new(8, @moon-qdrant.Distance::Dot)
  let json = @moon-qdrant.CollectionConfig::new_named(named).to_json()
  match field(json, "vectors") {
    Some(Object(vectors)) => {
      assert_true(vectors.length() == 2)
      match vectors.get("text") {
        Some(Object(text)) =>
          match text.get("size") {
            Some(Number(n, ..)) => assert_true(n == 4.0)
            _ => fail("expected text size")
          }
        _ => fail("expected text named vector")
      }
      match vectors.get("image") {
        Some(Object(image)) =>
          match image.get("distance") {
            Some(String(s)) => assert_true(s == "Dot")
            _ => fail("expected image distance")
          }
        _ => fail("expected image named vector")
      }
    }
    _ => fail("expected vectors object")
  }
}

///|
test "point struct serializes named vectors as a keyed object" {
  let named : Map[String, Array[Double]] = Map([])
  named["text"] = [0.1, 0.2, 0.3, 0.4]
  named["image"] = [1.0, 2.0]
  let json = @moon-qdrant.PointStruct::new_named(9, named, { "tag": "x" }).to_json()
  match field(json, "id") {
    Some(Number(n, ..)) => assert_true(n == 9.0)
    _ => fail("expected id")
  }
  match field(json, "vector") {
    Some(Object(vectors)) => {
      assert_true(vectors.length() == 2)
      match vectors.get("text") {
        Some(Array(arr)) => assert_true(arr.length() == 4)
        _ => fail("expected text vector array")
      }
    }
    _ => fail("expected named vector object")
  }
}

///|
test "point struct parses a named-vector object" {
  let json : Json = {
    "id": 5,
    "vector": { "text": [0.1, 0.2, 0.3, 0.4], "image": [1.0, 2.0] },
    "payload": { "tag": "alpha" },
  }
  match @moon-qdrant.PointStruct::from_json(json) {
    Some(point) => {
      assert_true(point.id == 5)
      match point.named_vectors {
        Some(named) => {
          assert_true(named.length() == 2)
          match named.get("text") {
            Some(vec) => assert_true(vec.length() == 4)
            None => fail("expected text vector")
          }
        }
        None => fail("expected named vectors")
      }
    }
    None => fail("expected a point struct")
  }
}

///|
test "dense point struct still parses without named vectors" {
  let json : Json = { "id": 5, "vector": [0.1, 0.2], "payload": {} }
  match @moon-qdrant.PointStruct::from_json(json) {
    Some(point) => {
      assert_true(point.vector.length() == 2)
      assert_true(point.named_vectors is None)
    }
    None => fail("expected a point struct")
  }
}

///|
test "named vector serializes name and vector" {
  let json = @moon-qdrant.NamedVector::new("text", [0.1, 0.2]).to_json()
  match field(json, "name") {
    Some(String(s)) => assert_true(s == "text")
    _ => fail("expected name")
  }
  match field(json, "vector") {
    Some(Array(arr)) => assert_true(arr.length() == 2)
    _ => fail("expected vector")
  }
}

///|
test "search params omits unset fields" {
  let json = @moon-qdrant.SearchParams::new(exact=Some(true)).to_json()
  match json {
    Object(members) => {
      match members.get("exact") {
        Some(_) => ()
        None => fail("expected exact")
      }
      match members.get("hnsw_ef") {
        None => ()
        _ => fail("hnsw_ef should be omitted")
      }
    }
    _ => fail("expected an object")
  }
}

///|
test "search params includes hnsw_ef when set" {
  let json = @moon-qdrant.SearchParams::new(hnsw_ef=Some(64)).to_json()
  match field(json, "hnsw_ef") {
    Some(Number(n, ..)) => assert_true(n == 64.0)
    _ => fail("expected hnsw_ef")
  }
}

///|
test "collection update serializes only set fields" {
  let update = @moon-qdrant.CollectionUpdate::new(replication_factor=Some(2))
  let json = update.to_json()
  match field(json, "params") {
    Some(Object(params)) =>
      match params.get("replication_factor") {
        Some(Number(n, ..)) => assert_true(n == 2.0)
        _ => fail("expected replication factor")
      }
    _ => fail("expected params")
  }
  match field(json, "vectors") {
    None => ()
    _ => fail("vectors should be omitted")
  }
}

///|
test "collection update serializes named vector updates" {
  let named : Map[String, @moon-qdrant.VectorParams] = Map([])
  named["text"] = @moon-qdrant.VectorParams::new(
    4,
    @moon-qdrant.Distance::Cosine,
  )
  let update = @moon-qdrant.CollectionUpdate::new(named_vectors=Some(named))
  let json = update.to_json()
  match field(json, "vectors") {
    Some(Object(vectors)) =>
      match vectors.get("text") {
        Some(Object(_)) => ()
        _ => fail("expected text vector params")
      }
    _ => fail("expected vectors object")
  }
}

///|
test "collection update keeps both dense and named vector configs" {
  let named : Map[String, @moon-qdrant.VectorParams] = Map([])
  named["text"] = @moon-qdrant.VectorParams::new(8, @moon-qdrant.Distance::Dot)
  let update = @moon-qdrant.CollectionUpdate::new(
    vectors=Some(
      @moon-qdrant.VectorParams::new(4, @moon-qdrant.Distance::Cosine),
    ),
    named_vectors=Some(named),
  )
  let json = update.to_json()
  match field(json, "vectors") {
    Some(Object(vectors)) => {
      assert_true(vectors.length() == 2)
      match vectors.get("") {
        Some(Object(params)) =>
          match params.get("size") {
            Some(Number(n, ..)) => assert_true(n == 4.0)
            _ => fail("expected dense size")
          }
        _ => fail("expected dense params under the empty name")
      }
      match vectors.get("text") {
        Some(Object(params)) =>
          match params.get("size") {
            Some(Number(n, ..)) => assert_true(n == 8.0)
            _ => fail("expected text size")
          }
        _ => fail("expected text params")
      }
    }
    _ => fail("expected vectors object")
  }
}

///|
test "collection update wraps dense vector params under the empty name" {
  // Qdrant >= 1.13 requires a vector name in PATCH updates; dense
  // collections use the empty name, so the wire shape must be
  // {"vectors": {"": {size, distance}}} rather than a bare params object.
  let update = @moon-qdrant.CollectionUpdate::new(
    vectors=Some(
      @moon-qdrant.VectorParams::new(4, @moon-qdrant.Distance::Cosine),
    ),
  )
  let json = update.to_json()
  match field(json, "vectors") {
    Some(Object(vectors)) =>
      match vectors.get("") {
        Some(Object(params)) =>
          match params.get("size") {
            Some(Number(n, ..)) => assert_true(n == 4.0)
            _ => fail("expected size under the empty vector name")
          }
        _ => fail("expected dense params under the empty name")
      }
    _ => fail("expected vectors object")
  }
}

///|
test "url_encode passes unreserved characters through" {
  assert_eq("demo_collection-2", @moon-qdrant.url_encode("demo_collection-2"))
  // '.' is percent-encoded because a literal "."/".." path segment would be
  // removed by the URL parser and hit the wrong endpoint.
  assert_eq("a%2Eb~c", @moon-qdrant.url_encode("a.b~c"))
  assert_eq("%2E%2E", @moon-qdrant.url_encode(".."))
}

///|
test "url_encode percent-encodes reserved characters" {
  assert_eq(
    "my%20col%2Flection%23x",
    @moon-qdrant.url_encode("my col/lection#x"),
  )
  assert_eq("%E4%B8%AD%E6%96%87", @moon-qdrant.url_encode("中文"))
}

///|
test "PayloadIndexInfo::from_json reads real descriptor shapes" {
  let json : Json = {
    "field_name": "tag",
    "data_type": "keyword",
    "points": 7,
    "params": { "is_tenant": true },
  }
  match @moon-qdrant.PayloadIndexInfo::from_json(json) {
    Some(info) => {
      assert_true(info.field_name == "tag")
      assert_true(info.data_type == "keyword")
      match info.points_count {
        Some(n) => assert_true(n == 7L)
        None => fail("expected points count")
      }
      // No separate field_schema key: the descriptor is the whole object.
      match info.field_schema {
        Some(Object(m)) => assert_true(m.contains("params"))
        _ => fail("expected the descriptor object")
      }
    }
    None => fail("expected payload index info")
  }
}

///|
test "url_encode combines surrogate pairs into 4-byte UTF-8" {
  // U+1F44D thumbs-up arrives as the surrogate pair D83D DC4D and must be
  // encoded as its full code point (F0 9F 91 8D), not as two broken
  // 3-byte encodings of the surrogates.
  assert_eq("%F0%9F%91%8D", @moon-qdrant.url_encode("👍"))
  // Mixed BMP and supplementary-plane characters.
  assert_eq("col%F0%9F%91%8D%E4%B8%AD", @moon-qdrant.url_encode("col👍中"))
  // Lone surrogates are malformed UTF-16: use U+FFFD, not invalid UTF-8.
  let high = Int32::unsafe_to_char(0xD83D).to_string()
  let low = Int32::unsafe_to_char(0xDC4D).to_string()
  assert_eq("%EF%BF%BD", @moon-qdrant.url_encode(high))
  assert_eq("%EF%BF%BD", @moon-qdrant.url_encode(low))
}

///|
test "snapshot info parses a snapshot entry" {
  let json : Json = {
    "name": "snap-1",
    "creation_time": "2026-09-20T10:00:00",
    "size": 12345,
  }
  match @moon-qdrant.SnapshotInfo::from_json(json) {
    Some(info) => {
      assert_true(info.name == "snap-1")
      match info.creation_time {
        Some(t) => assert_true(t == "2026-09-20T10:00:00")
        None => fail("expected creation time")
      }
      match info.size {
        Some(n) => assert_true(n == 12345)
        None => fail("expected size")
      }
    }
    None => fail("expected snapshot info")
  }
}

///|
test "snapshots list parses the standard response" {
  let json : Json = {
    "result": [
      { "name": "snap-1", "size": 10 },
      { "name": "snap-2", "size": 20 },
    ],
    "status": "ok",
  }
  match @moon-qdrant.parse_snapshots(json) {
    Some(snaps) => {
      assert_true(snaps.length() == 2)
      assert_true(snaps[1].name == "snap-2")
    }
    None => fail("expected snapshots")
  }
}

///|
test "payload index info parses an index entry" {
  let json : Json = {
    "data_type": "keyword",
    "field_schema": "keyword",
    "points": 3,
  }
  match @moon-qdrant.PayloadIndexInfo::from_json(json) {
    Some(index) => assert_true(index.data_type == "keyword")
    None => fail("expected payload index info")
  }
}

///|
test "payload index list parses the collection-info response" {
  let json : Json = {
    "result": {
      "payload_schema": {
        "tag": { "data_type": "keyword", "points": 3 },
        "price": { "data_type": "integer", "points": 3 },
      },
    },
    "status": "ok",
  }
  match @moon-qdrant.parse_payload_indexes(json) {
    Some(indexes) => {
      assert_true(indexes.length() == 2)
      // Qdrant's payload_schema is a map; do not depend on iteration order.
      let mut tag_ok = false
      let mut price_ok = false
      for index in indexes {
        if index.field_name == "tag" {
          tag_ok = index.data_type == "keyword"
          match index.points_count {
            Some(n) => tag_ok = tag_ok && n == 3L
            None => ()
          }
          match index.field_schema {
            Some(Object(m)) => tag_ok = tag_ok && m.contains("data_type")
            _ => ()
          }
        } else if index.field_name == "price" {
          price_ok = index.data_type == "integer"
        } else {
          fail("unexpected field name: " + index.field_name)
        }
      }
      assert_true(tag_ok)
      assert_true(price_ok)
    }
    None => fail("expected payload indexes")
  }
}

///|
test "facet hit parses value and count" {
  let json : Json = { "value": "alpha", "count": 3 }
  match @moon-qdrant.FacetHit::from_json(json) {
    Some(hit) => {
      assert_true(hit.count == 3)
      match hit.value {
        String(s) => assert_true(s == "alpha")
        _ => fail("expected string value")
      }
    }
    None => fail("expected a facet hit")
  }
}

///|
test "facet result parses hits and exact flag" {
  let json : Json = {
    "hits": [{ "value": "alpha", "count": 3 }, { "value": "beta", "count": 1 }],
    "exact": true,
  }
  match @moon-qdrant.FacetResult::from_json(json) {
    Some(fr) => {
      assert_true(fr.hits.length() == 2)
      assert_true(fr.hits[1].count == 1)
      assert_true(fr.exact)
    }
    None => fail("expected a facet result")
  }
}

///|
test "query result parses like a search result" {
  let json : Json = {
    "result": [
      { "id": 1, "version": 0, "score": 0.99, "payload": { "tag": "alpha" } },
      { "id": 2, "version": 0, "score": 0.50, "payload": null },
    ],
    "status": "ok",
  }
  match @moon-qdrant.parse_query_result(json) {
    Some(hits) => {
      assert_true(hits.length() == 2)
      assert_true(hits[0].id == 1)
      assert_true(hits[0].score == 0.99)
    }
    None => fail("expected a query result")
  }
}

///|
test "search group parses hits and group id" {
  let json : Json = {
    "hits": [
      { "id": 1, "version": 0, "score": 0.99, "payload": { "tag": "alpha" } },
      { "id": 3, "version": 0, "score": 0.80, "payload": { "tag": "alpha" } },
    ],
    "id": "alpha",
  }
  match @moon-qdrant.ScoredPointGroup::from_json(json) {
    Some(group) => {
      assert_true(group.hits.length() == 2)
      assert_true(group.hits[1].id == 3)
      match group.id {
        String(s) => assert_true(s == "alpha")
        _ => fail("expected string group id")
      }
    }
    None => fail("expected a search group")
  }
}

///|
test "grouped search result parses the standard response" {
  let json : Json = {
    "result": {
      "groups": [
        {
          "hits": [{ "id": 1, "version": 0, "score": 0.99, "payload": {} }],
          "id": "alpha",
        },
        {
          "hits": [{ "id": 2, "version": 0, "score": 0.50, "payload": {} }],
          "id": "beta",
        },
      ],
    },
    "status": "ok",
  }
  match @moon-qdrant.parse_search_groups(json) {
    Some(groups) => {
      assert_true(groups.length() == 2)
      assert_true(groups[1].hits[0].id == 2)
    }
    None => fail("expected search groups")
  }
}

///|
test "collection lock parses write flag and message" {
  let json : Json = { "write": true, "error_message": "locked for writes" }
  match @moon-qdrant.CollectionLock::from_json(json) {
    Some(lock) => {
      assert_true(lock.write)
      match lock.error_message {
        Some(msg) => assert_true(msg == "locked for writes")
        None => fail("expected error message")
      }
    }
    None => fail("expected a collection lock")
  }
}

///|
test "collection lock tolerates a missing error message" {
  let json : Json = { "write": false }
  match @moon-qdrant.CollectionLock::from_json(json) {
    Some(lock) => {
      assert_true(!lock.write)
      assert_true(lock.error_message is None)
    }
    None => fail("expected a collection lock")
  }
}

///|
test "service info parses version and commit" {
  // Qdrant serves instance details at GET / without a result wrapper.
  let json : Json = {
    "title": "qdrant",
    "version": "1.14.0",
    "commit": "abc123",
  }
  match @moon-qdrant.ServiceInfo::from_json(json) {
    Some(info) => {
      match info.version {
        Some(v) => assert_true(v == "1.14.0")
        None => fail("expected version")
      }
      match info.commit {
        Some(c) => assert_true(c == "abc123")
        None => fail("expected commit")
      }
    }
    None => fail("expected service info")
  }
}

///|

///|
/// A JSON number whose textual representation keeps the exact u64 value.
fn exact_num(text : String) -> Json {
  // The double is only a fallback; the repr keeps the exact u64 text.
  Json::number((0).to_double(), repr=text)
}

///|
test "parse_int64 reads signed and unsigned decimal text" {
  match @moon-qdrant.parse_int64("42") {
    Some(v) => assert_true(v == 42L)
    None => fail("expected 42")
  }
  match @moon-qdrant.parse_int64("-7") {
    Some(v) => assert_true(v == -7L)
    None => fail("expected -7")
  }
  match @moon-qdrant.parse_int64("4992814939605239476") {
    Some(v) => assert_true(v.to_string() == "4992814939605239476")
    None => fail("expected the full u64 value")
  }
}

///|
test "parse_int64 rejects malformed input" {
  assert_true(@moon-qdrant.parse_int64("") is None)
  assert_true(@moon-qdrant.parse_int64("-") is None)
  assert_true(@moon-qdrant.parse_int64("12a") is None)
  assert_true(@moon-qdrant.parse_int64("1.5") is None)
}

///|
test "parse_int64 refuses values above Int64::max instead of wrapping" {
  // A point id or count above 2^63-1 cannot be represented; wrapping would
  // silently turn it into a negative id that later targets the wrong point.
  assert_true(@moon-qdrant.parse_int64("9223372036854775808") is None)
  assert_true(@moon-qdrant.parse_int64("18446744073709551615") is None)
  assert_true(
    @moon-qdrant.parse_int64("9223372036854775807")
    is Some(9223372036854775807L),
  )
  // A point carrying such an id fails to parse instead of returning a bad id.
  let json : Json = {
    "id": exact_num("18446744073709551615"),
    "vector": [0.1, 0.2, 0.3, 0.4],
  }
  assert_true(@moon-qdrant.PointStruct::from_json(json) is None)
}

///|
test "int64_of_json keeps the exact value via the textual representation" {
  // Json::number with an explicit repr preserves the original decimal text,
  // so u64 peer ids survive exactly as the Qdrant server sent them.
  let json = Json::object({ "peer_id": exact_num("4992814939605239476") })
  match json {
    Object(members) =>
      match @moon-qdrant.int64_of_json(members["peer_id"]) {
        Some(v) => assert_true(v.to_string() == "4992814939605239476")
        None => fail("expected the full u64 value")
      }
    _ => fail("expected an object")
  }
}

///|
test "int64_of_json falls back to the double for repr-less numbers" {
  let json = Json::number(7.0)
  match @moon-qdrant.int64_of_json(json) {
    Some(v) => assert_true(v == 7L)
    None => fail("expected 7")
  }
  assert_true(@moon-qdrant.int64_of_json(Json::string("x")) is None)
}

///|
test "int64_of_json converts repr-less large doubles exactly" {
  // The MoonBit JSON lexer keeps repr=None for integers inside 2^53, so a
  // server response like {"id": 3000000000} arrives as a bare double and
  // must convert to Int64 without saturating at Int32.
  let json = Json::number(3000000000.0)
  match @moon-qdrant.int64_of_json(json) {
    Some(v) => assert_true(v == 3000000000L)
    None => fail("expected 3000000000")
  }
}

///|
test "int64_to_json keeps the exact decimal text for u64 peer ids" {
  // A u64 peer id beyond 2^53 must not be rounded by the double fallback.
  let json = @moon-qdrant.int64_to_json(4992814939605239477L)
  match json {
    Object(_) => fail("expected a number")
    _ => ()
  }
  assert_true(json.stringify() == "4992814939605239477")
  // small ids stay plain numbers
  let small = @moon-qdrant.int64_to_json(12L)
  assert_true(small.stringify() == "12")
}

///|
test "int64_to_json serializes as a plain number" {
  let json = @moon-qdrant.int64_to_json(12L)
  match json {
    Number(n, ..) => assert_true(n == 12.0)
    _ => fail("expected a number")
  }
}

///|
test "point_ids_to_json keeps ids around and above 2^53 exact" {
  // delete_points, retrieve_points and the payload selectors all go through
  // this helper. Converting an id with to_double() would collapse
  // 9007199254740993 onto 9007199254740992 and hit the neighbouring point.
  let ids = @moon-qdrant.point_ids_to_json([
    1L, 9007199254740992L, 9007199254740993L, 9007199254740995L,
  ])
  assert_true(
    ids.stringify() == "[1,9007199254740992,9007199254740993,9007199254740995]",
  )
  match ids {
    Array(arr) => {
      assert_true(@moon-qdrant.int64_of_json(arr[2]) == Some(9007199254740993L))
      assert_true(@moon-qdrant.int64_of_json(arr[3]) == Some(9007199254740995L))
    }
    _ => fail("expected an array")
  }
}

///|
test "point upsert and response decoding keep ids above 2^53" {
  let id = 9007199254740993L
  let point = @moon-qdrant.PointStruct::new(id, [0.1, 0.2], { "tag": "big" })
  match field(point.to_json(), "id") {
    Some(num) => {
      assert_true(num.stringify() == "9007199254740993")
      assert_true(@moon-qdrant.int64_of_json(num) == Some(id))
    }
    None => fail("expected an id")
  }
  // A real Qdrant response carries the id as a JSON number. It must be read
  // from the original decimal text, not from the rounded Double.
  let reply = @json.parse(
    "{\"id\":9007199254740993,\"vector\":[0.1,0.2],\"payload\":{\"tag\":\"big\"}}",
  ) catch {
    _ => Json::null()
  }
  match @moon-qdrant.PointStruct::from_json(reply) {
    Some(p) => assert_true(p.id == id)
    None => fail("expected the exact point id")
  }
}

///|
test "peer info parses uri and heartbeat fields" {
  let parsed = Json::object({
    "uri": Json::string("http://peer:6335"),
    "last_hb_secs_ago": exact_num("3"),
    "last_resp_secs_ago": Json::null(),
    "last_update_secs_ago": exact_num("0"),
  })
  match @moon-qdrant.PeerInfo::from_json(parsed) {
    Some(info) => {
      match info.uri {
        Some(u) => assert_true(u == "http://peer:6335")
        None => fail("expected uri")
      }
      match info.last_hb_secs_ago {
        Some(v) => assert_true(v == 3L)
        None => fail("expected last_hb_secs_ago")
      }
      assert_true(info.last_resp_secs_ago is None)
    }
    None => fail("expected peer info")
  }
}

///|
test "raft info parses leader, role and voter flag" {
  let parsed = Json::object({
    "term": exact_num("1"),
    "commit": exact_num("3"),
    "pending_operations": exact_num("0"),
    "leader": exact_num("4992814939605239476"),
    "role": Json::string("Leader"),
    "is_voter": Json::boolean(true),
  })
  match @moon-qdrant.RaftInfo::from_json(parsed) {
    Some(raft) => {
      match raft.role {
        Some(r) => assert_true(r == "Leader")
        None => fail("expected role")
      }
      match raft.is_voter {
        Some(v) => assert_true(v)
        None => fail("expected is_voter")
      }
      match raft.leader {
        Some(v) => assert_true(v.to_string() == "4992814939605239476")
        None => fail("expected leader")
      }
    }
    None => fail("expected raft info")
  }
}

///|
test "cluster info parses the full result object" {
  let parsed = Json::object({
    "status": Json::string("enabled"),
    "peer_id": exact_num("4992814939605239476"),
    "peers": Json::object({
      "4992814939605239476": Json::object({
        "uri": Json::string("http://qdrant-0:6335"),
        "last_hb_secs_ago": exact_num("0"),
      }),
    }),
    "raft_info": Json::object({
      "term": exact_num("1"),
      "commit": exact_num("3"),
      "pending_operations": exact_num("0"),
      "leader": exact_num("4992814939605239476"),
      "role": Json::string("Leader"),
      "is_voter": Json::boolean(true),
    }),
  })
  match @moon-qdrant.ClusterInfo::from_json(parsed) {
    Some(info) => {
      assert_true(info.status == "enabled")
      assert_true(info.peer_id == "4992814939605239476")
      assert_true(info.peers.length() == 1)
      match info.peers.get("4992814939605239476") {
        Some(peer) =>
          match peer.uri {
            Some(u) => assert_true(u == "http://qdrant-0:6335")
            None => fail("expected peer uri")
          }
        None => fail("expected the peer entry")
      }
      match info.raft_info {
        Some(raft) =>
          match raft.role {
            Some(r) => assert_true(r == "Leader")
            None => fail("expected role")
          }
        None => fail("expected raft info")
      }
    }
    None => fail("expected cluster info")
  }
}

///|
test "collection cluster info parses local, remote shards and transfers" {
  let parsed = Json::object({
    "peer_id": exact_num("4992814939605239476"),
    "shard_count": exact_num("1"),
    "local_shards": Json::array([
      Json::object({
        "shard_id": exact_num("0"),
        "points_count": exact_num("3761"),
        "state": Json::string("Active"),
      }),
    ]),
    "remote_shards": Json::array([
      Json::object({
        "shard_id": exact_num("0"),
        "peer_id": exact_num("4992814939605239477"),
        "state": Json::string("Active"),
      }),
    ]),
    "shard_transfers": Json::array([
      Json::object({
        "shard_id": exact_num("0"),
        "from": exact_num("4992814939605239476"),
        "to": exact_num("4992814939605239477"),
        "method": Json::string("stream_records"),
      }),
    ]),
  })
  match @moon-qdrant.CollectionClusterInfo::from_json(parsed) {
    Some(info) => {
      assert_true(info.shard_count == 1L)
      assert_true(info.local_shards.length() == 1)
      assert_true(info.local_shards[0].points_count == 3761L)
      assert_true(info.local_shards[0].state == "Active")
      assert_true(info.remote_shards.length() == 1)
      assert_true(info.remote_shards[0].peer_id == "4992814939605239477")
      assert_true(info.shard_transfers.length() == 1)
      assert_true(info.shard_transfers[0].to == "4992814939605239477")
      match info.shard_transfers[0].method_name {
        Some(m) => assert_true(m == "stream_records")
        None => fail("expected transfer method")
      }
    }
    None => fail("expected collection cluster info")
  }
}

///|
test "collection cluster op body wraps replicate_shard parameters" {
  let body = @moon-qdrant.collection_cluster_op_body(
    "replicate_shard",
    0L,
    from_peer_id=Some("1"),
    to_peer_id=Some("2"),
  )
  // Qdrant's ClusterOperations is an untagged enum of single-key objects.
  // A flat body carrying "method" / "shard_id" matches no variant (HTTP 400).
  assert_true(field(body, "method") is None)
  assert_true(field(body, "shard_id") is None)
  let params = match field(body, "replicate_shard") {
    Some(Object(m)) => m
    _ => fail("expected a replicate_shard object")
  }
  match params.get("shard_id") {
    Some(Number(n, ..)) => assert_true(n == 0.0)
    _ => fail("expected shard_id")
  }
  match params.get("from_peer_id") {
    Some(Number(n, ..)) => assert_true(n == 1.0)
    _ => fail("expected from_peer_id")
  }
  match params.get("to_peer_id") {
    Some(Number(n, ..)) => assert_true(n == 2.0)
    _ => fail("expected to_peer_id")
  }
  assert_true(params.get("peer_id") is None)
}

///|
test "collection cluster op body keeps u64 shard and peer ids exact" {
  let body = @moon-qdrant.collection_cluster_op_body(
    "drop_replica",
    9007199254740993L,
    peer_id=Some("9007199254740995"),
  )
  assert_true(field(body, "method") is None)
  let params = match field(body, "drop_replica") {
    Some(Object(m)) => m
    _ => fail("expected a drop_replica object")
  }
  assert_true(
    @moon-qdrant.int64_of_json(params["shard_id"]) == Some(9007199254740993L),
  )
  assert_true(
    @moon-qdrant.int64_of_json(params["peer_id"]) == Some(9007199254740995L),
  )
  match params.get("shard_id") {
    Some(n) => assert_true(n.stringify() == "9007199254740993")
    _ => fail("expected shard_id")
  }
  assert_true(params.get("from_peer_id") is None)
  assert_true(params.get("to_peer_id") is None)
}

///|
test "peer ids beyond Int64::max keep their exact wire text" {
  // Qdrant peer ids are random u64 values; this one exceeds Int64::max.
  let text = "18446744073709551615"
  let body = @moon-qdrant.collection_cluster_op_body(
    "drop_replica",
    0L,
    peer_id=Some(text),
  )
  let params = match field(body, "drop_replica") {
    Some(Object(m)) => m
    _ => fail("expected a drop_replica object")
  }
  // The number keeps its exact decimal text on the wire even though the
  // in-memory double value is only approximate.
  match params.get("peer_id") {
    Some(Number(n, repr~)) => {
      assert_true(repr == Some(text))
      assert_true(n > 1.8e19)
    }
    _ => fail("expected peer_id")
  }
  // Round-trip through the parser: the response text yields the same id.
  match @moon-qdrant.u64_text_of_json(params["peer_id"]) {
    Some(v) => assert_true(v == text)
    None => fail("expected u64 text")
  }
}

///|
test "malformed models return None instead of raising" {
  // cluster info needs status, peer_id and peers
  assert_true(@moon-qdrant.ClusterInfo::from_json(Json::object({})) is None)
  // peer info must be an object
  assert_true(@moon-qdrant.PeerInfo::from_json(Json::string("x")) is None)
  // raft info must be an object
  assert_true(@moon-qdrant.RaftInfo::from_json(Json::number(1.0)) is None)
  // local shard requires shard_id, points_count and state
  assert_true(
    @moon-qdrant.LocalShardInfo::from_json(Json::object({ "shard_id": 0 }))
    is None,
  )
  // collection cluster info requires all sections
  assert_true(
    @moon-qdrant.CollectionClusterInfo::from_json(Json::object({})) is None,
  )
}

///|
test "model parsers reject malformed input instead of raising" {
  // VectorParams: missing size or distance
  assert_true(
    @moon-qdrant.VectorParams::from_json(Json::object({ "size": 4 })) is None,
  )
  assert_true(
    @moon-qdrant.VectorParams::from_json(Json::object({ "distance": "Cosine" }))
    is None,
  )
  assert_true(@moon-qdrant.VectorParams::from_json(Json::string("x")) is None)
  // PointStruct: missing id
  assert_true(
    @moon-qdrant.PointStruct::from_json(Json::object({ "vector": [1.0, 2.0] }))
    is None,
  )
  // PointStruct: empty vector array
  assert_true(
    @moon-qdrant.PointStruct::from_json(
      Json::object({ "id": 1, "vector": Json::array([]) }),
    )
    is None,
  )
  // PointStruct: non-numeric vector element
  assert_true(
    @moon-qdrant.PointStruct::from_json(
      Json::object({ "id": 1, "vector": Json::array([Json::string("x")]) }),
    )
    is None,
  )
  // PointStruct: named vectors empty map
  assert_true(
    @moon-qdrant.PointStruct::from_json(
      Json::object({ "id": 1, "vector": Json::object({}) }),
    )
    is None,
  )
  // CollectionList: missing result
  assert_true(
    @moon-qdrant.CollectionList::from_json(Json::object({ "status": "ok" }))
    is None,
  )
  // search result: result is not an array
  assert_true(
    @moon-qdrant.parse_search_result(
      Json::object({ "result": Json::object({}) }),
    )
    is None,
  )
  // search result: hit entry is malformed
  assert_true(
    @moon-qdrant.parse_search_result(
      Json::object({ "result": Json::array([Json::string("x")]) }),
    )
    is None,
  )
  // count result: missing count
  assert_true(@moon-qdrant.parse_count_result(Json::object({})) is None)
  // retrieve result: result is not an array
  assert_true(
    @moon-qdrant.parse_retrieve_result(
      Json::object({ "result": Json::object({}) }),
    )
    is None,
  )
  // aliases: result is not an array
  assert_true(
    @moon-qdrant.parse_aliases(Json::object({ "result": Json::object({}) }))
    is None,
  )
  // snapshots: result is not an array
  assert_true(
    @moon-qdrant.parse_snapshots(Json::object({ "result": Json::object({}) }))
    is None,
  )
  // payload indexes: payload_schema missing
  assert_true(
    @moon-qdrant.parse_payload_indexes(
      Json::object({ "result": Json::object({}) }),
    )
    is None,
  )
  // facet result: missing hits
  assert_true(
    @moon-qdrant.FacetResult::from_json(Json::object({ "exact": true })) is None,
  )
  // query result: result is not an array
  assert_true(
    @moon-qdrant.parse_query_result(
      Json::object({ "result": Json::object({}) }),
    )
    is None,
  )
  // search groups: result without groups
  assert_true(
    @moon-qdrant.parse_search_groups(
      Json::object({ "result": Json::object({}) }),
    )
    is None,
  )
  // collection lock: write flag must be a boolean
  assert_true(
    @moon-qdrant.CollectionLock::from_json(
      Json::object({ "write": Json::string("yes") }),
    )
    is None,
  )
  // service info must be an object
  assert_true(@moon-qdrant.ServiceInfo::from_json(Json::number(1.0)) is None)
}

///|
test "nested parser guards reject bad entries inside arrays and maps" {
  // scored point: missing id or score
  assert_true(
    @moon-qdrant.ScoredPoint::from_json(Json::object({ "score": 0.5 })) is None,
  )
  assert_true(
    @moon-qdrant.ScoredPoint::from_json(Json::object({ "id": 1 })) is None,
  )
  // search groups: a group entry that is not an object
  assert_true(
    @moon-qdrant.parse_search_groups(
      Json::object({ "result": Json::object({ "groups": [1.0] }) }),
    )
    is None,
  )
  // cluster info: a peer entry that does not parse
  let bad_peer = Json::object({
    "status": "enabled",
    "peer_id": Json::number(1.0),
    "peers": Json::object({ "1": Json::string("not-an-object") }),
  })
  assert_true(@moon-qdrant.ClusterInfo::from_json(bad_peer) is None)
  // collection cluster info: a local shard entry that does not parse
  let bad_shard = Json::object({
    "peer_id": Json::number(1.0),
    "shard_count": Json::number(1.0),
    "local_shards": Json::array([Json::object({ "shard_id": 0 })]),
    "remote_shards": Json::array([]),
    "shard_transfers": Json::array([]),
  })
  assert_true(@moon-qdrant.CollectionClusterInfo::from_json(bad_shard) is None)
  // collection cluster info: remote shards must be an array
  let bad_remote = Json::object({
    "peer_id": Json::number(1.0),
    "shard_count": Json::number(1.0),
    "local_shards": Json::array([]),
    "remote_shards": Json::object({}),
    "shard_transfers": Json::array([]),
  })
  assert_true(@moon-qdrant.CollectionClusterInfo::from_json(bad_remote) is None)
}

///|
test "shard_source_peer picks a peer holding the requested shard" {
  let layout_json = Json::object({
    "peer_id": Json::number(1.0),
    "shard_count": Json::number(2.0),
    "local_shards": Json::array([
      Json::object({
        "shard_id": Json::number(1.0),
        "points_count": Json::number(0.0),
        "state": Json::string("Active"),
      }),
    ]),
    "remote_shards": Json::array([
      Json::object({
        "shard_id": Json::number(0.0),
        "peer_id": Json::number(2.0),
        "state": Json::string("Active"),
      }),
    ]),
    "shard_transfers": Json::array([]),
  })
  match @moon-qdrant.CollectionClusterInfo::from_json(layout_json) {
    Some(layout) => {
      // remote shard 0 -> its peer, local shard 1 -> the local peer,
      // unknown shard -> local peer fallback
      assert_true(@moon-qdrant.shard_source_peer(layout, 0L) == "2")
      assert_true(@moon-qdrant.shard_source_peer(layout, 1L) == "1")
      assert_true(@moon-qdrant.shard_source_peer(layout, 99L) == "1")
    }
    None => fail("expected a collection cluster layout")
  }
}

///|
test "point struct parses responses that omit vector and payload" {
  // with_vector=false and with_payload=false make Qdrant drop those keys
  let id_only : Json = { "id": 1 }
  match @moon-qdrant.PointStruct::from_json(id_only) {
    Some(p) => {
      assert_true(p.id == 1L)
      assert_true(p.vector.is_empty())
      assert_true(p.named_vectors is None)
      match p.payload {
        Object(_) => ()
        _ => fail("expected an empty payload object")
      }
    }
    None => fail("expected a point without a vector")
  }
  let with_payload : Json = { "id": 2, "payload": { "tag": "alpha" } }
  match @moon-qdrant.PointStruct::from_json(with_payload) {
    Some(p) => assert_true(p.id == 2L && p.vector.is_empty())
    None => fail("expected a point without a vector")
  }
  let null_fields : Json = { "id": 3, "vector": null, "payload": null }
  match @moon-qdrant.PointStruct::from_json(null_fields) {
    Some(p) => assert_true(p.id == 3L && p.vector.is_empty())
    None => fail("expected a point with a null vector")
  }
}

///|
test "parse_int64 accepts Int64::min" {
  assert_true(
    @moon-qdrant.parse_int64("-9223372036854775808")
    is Some(-9223372036854775808L),
  )
  assert_true(@moon-qdrant.parse_int64("-9223372036854775809") is None)
}

///|
test "int64_of_json rejects out-of-range exponent numbers" {
  // 1e19 has no decimal repr; Double::to_int64 saturates to Int64::max,
  // which would silently turn an invalid id into a real point.
  assert_true(@moon-qdrant.int64_of_json(@json.parse("1e19")) is None)
  assert_true(@moon-qdrant.int64_of_json(@json.parse("-1e19")) is None)
  // 2^63 itself rounds to the same Double as the max literal; it must be
  // rejected too instead of saturating to Int64::max.
  assert_true(
    @moon-qdrant.int64_of_json(@json.parse("9.223372036854776e18")) is None,
  )
  assert_true(
    @moon-qdrant.int64_of_json(@json.parse("1e18"))
    is Some(1000000000000000000L),
  )
}

///|
test "u64_text_of_json rejects out-of-range exponent numbers" {
  assert_true(@moon-qdrant.u64_text_of_json(@json.parse("1e19")) is None)
  assert_true(
    @moon-qdrant.u64_text_of_json(@json.parse("1e18"))
    is Some("1000000000000000000"),
  )
  assert_true(
    @moon-qdrant.u64_text_of_json(exact_num("18446744073709551615"))
    is Some("18446744073709551615"),
  )
}

///|
test "VectorParams::from_json rejects a fractional or negative size" {
  let fractional : Json = { "size": 4.9, "distance": "Cosine" }
  assert_true(@moon-qdrant.VectorParams::from_json(fractional) is None)
  let negative : Json = { "size": -1, "distance": "Cosine" }
  assert_true(@moon-qdrant.VectorParams::from_json(negative) is None)
  let valid : Json = { "size": 4, "distance": "Cosine" }
  match @moon-qdrant.VectorParams::from_json(valid) {
    Some(v) => assert_true(v.size == 4)
    None => fail("expected valid vector params")
  }
}

///|
test "peer_id_to_json rejects non-decimal text instead of injecting JSON" {
  let malformed = try {
    let _ = @moon-qdrant.peer_id_to_json("abc")
    false
  } catch {
    _ => true
  }
  assert_true(malformed)
  let injected = try {
    let _ = @moon-qdrant.peer_id_to_json("1, \"injected\": 99")
    false
  } catch {
    _ => true
  }
  assert_true(injected)
  let empty = try {
    let _ = @moon-qdrant.peer_id_to_json("")
    false
  } catch {
    _ => true
  }
  assert_true(empty)
  // Valid u64 text above Int64::max is still emitted verbatim.
  let big = @moon-qdrant.peer_id_to_json("18446744073709551615")
  assert_true(big.stringify() == "18446744073709551615")
}
