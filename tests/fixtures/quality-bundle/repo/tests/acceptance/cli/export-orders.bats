#!/usr/bin/env bats
# An existing acceptance test of the invented order-export product (fixture).

@test "the export of an empty day prints the header only" {
  run orderctl export --day 2026-01-01
  [ "$output" = "order_id,total" ]
}
