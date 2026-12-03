package model

import (
	"encoding/json"
	"os"
	"testing"
)

func TestModel(t *testing.T) {
	body, err := os.ReadFile("event.json")
	if err != nil {
		t.Fatal(err)
	}
	var e LambdaEvent[[]int]
	if err = json.Unmarshal(body, &e); err != nil {
		t.Fatal(err)
	}
	if *e.Context.InvocationId != "attempt" || e.Context.Identity.IdentityPoolId != "pool" ||
		e.Context.ClientContext.Custom["hello"] != "world" || len(e.Payload) != 3 || e.Payload[1] != 2 {
		t.Fatal(e)
	}
}
