package main

import (
	"fadews.local/ric"
	"fmt"
	"io"
	"os"
)

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func main() {
	c, err := ric.New(os.Getenv("AWS_LAMBDA_RUNTIME_API"), "go")
	check(err)
	defer c.Close()
	if mode := os.Getenv("SNAP_TEST"); mode != "" {
		check(c.SnapStart(func() error {
			fmt.Println("before")
			if mode == "before" {
				return fmt.Errorf("before")
			}
			return nil
		}, func(seed [32]byte) error {
			fmt.Printf("after %x\n", seed[:8])
			if mode == "after" {
				return fmt.Errorf("after")
			}
			return nil
		}))
		fmt.Println("ready")
		return
	}
	msg := []byte("{}")
	check(c.InitError("Init", msg))
	check(c.RestoreNext())
	check(c.RestoreError("Restore", msg))
	for i := 1; i <= 4; i++ {
		e, err := c.Next()
		check(err)
		if e.Header[ric.Tenant] != "tenant" || e.DeadlineMS != 1900000000000 {
			panic("metadata")
		}
		if e.Header[ric.Trace] != "trace-123" || e.Header[ric.ARN] != "arn:example" ||
			e.Header[ric.Context] != "context" || e.Header[ric.Identity] != "identity" {
			panic("metadata")
		}
		r := e.Reply()
		r.ContentType = e.Header[ric.ContentType]
		switch i {
		case 1:
			check(c.Respond(r, e.Body))
		case 2:
			check(c.InvocationError(r, msg, "Handler", "trace"))
		default:
			s, err := c.Stream(r)
			check(err)
			defer s.Abort()
			write := func(data []byte) { _, err := s.Write(data); check(err) }
			write([]byte("first"))
			_, err = io.ReadFull(os.Stdin, make([]byte, 1))
			check(err)
			if i == 3 {
				write(nil)
				for j := 0; j < 4; j++ {
					write(e.Body)
				}
				check(s.Close())
			} else {
				check(s.Fail("Midstream", msg))
			}
		}
	}
}
