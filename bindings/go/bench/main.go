package main

import (
	"fadews.local/ric"
	"os"
	"strconv"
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
	n, err := strconv.Atoi(os.Args[1])
	check(err)
	chunks, err := strconv.Atoi(os.Args[2])
	check(err)
	for i := 0; i < n; i++ {
		e, err := c.Next()
		check(err)
		r := e.Reply()
		r.ContentType = e.Header[ric.ContentType]
		if chunks == 0 {
			check(c.Respond(r, e.Body))
		} else {
			s, err := c.Stream(r)
			check(err)
			for j := 0; j < chunks; j++ {
				_, err = s.Write(e.Body)
				check(err)
			}
			check(s.Close())
		}
	}
}
