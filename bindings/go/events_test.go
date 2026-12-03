//go:build ric_events

package ric

import "testing"

func TestEventCheck(t *testing.T) {
	if CheckEvent("sqs::SqsEvent", []byte(`{"Records":[]}`)) != 0 ||
		CheckEvent("sqs::SqsEvent", []byte("{}")) != 2 ||
		CheckEvent("missing", []byte("{}")) != 1 {
		t.Fatal("unexpected event decode status")
	}
}
