package main

import (
	"bench.local/replay/model"
	"encoding/json"
	"fadews.local/ric"
	"os"
	"strconv"
	"time"
)

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(data []byte) any {
	var d any
	check(json.Unmarshal(data, &d))
	return d
}
func total(v any) int {
	ops := v.(map[string]any)["InitialExecutionState"].(map[string]any)["Operations"].([]any)
	n := len(ops)
	for _, op := range ops {
		if step, ok := op.(map[string]any)["StepDetails"]; ok {
			n += len(step.(map[string]any)["Result"].(string))
		}
	}
	return n
}
func main() {
	mode := os.Args[1]
	n, err := strconv.Atoi(os.Args[2])
	check(err)
	if mode == "replay" {
		c, err := ric.New(os.Getenv("AWS_LAMBDA_RUNTIME_API"), "go")
		check(err)
		defer c.Close()
		for i := 0; i < n; i++ {
			e, err := c.Next()
			check(err)
			check(c.Respond(e.Reply(), []byte(strconv.Itoa(total(decode(e.Body))))))
		}
		return
	}
	data, err := os.ReadFile(os.Args[3])
	check(err)
	samples := make([]int64, n)
	for i := range samples {
		t := time.Now()
		if mode == "context" {
			var e model.LambdaEvent[any]
			check(json.Unmarshal(data, &e.Context))
			e.Payload = decode([]byte("null"))
			samples[i] = time.Since(t).Nanoseconds()
			if e.Context.Identity.IdentityPoolId != "pool" || e.Payload != nil {
				panic("context")
			}
		} else {
			d := decode(data)
			samples[i] = time.Since(t).Nanoseconds()
			if mode == "objects" {
				if d.([]any)[9999].(map[string]any)["id"].(float64) != 9999 {
					panic("objects")
				}
			} else if total(d) != 41+32*180226 {
				panic("durable")
			}
		}
	}
	check(json.NewEncoder(os.Stdout).Encode(samples))
}
