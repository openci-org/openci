package main

import (
	"io"
	"log"
	"net/http"
)

func main() {
	http.HandleFunc("POST /functions/v1/github-webhook", func(w http.ResponseWriter, r *http.Request) {
		event := r.Header.Get("X-GitHub-Event")
		log.Println(event)

		body, err := io.ReadAll(r.Body)
		if err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		log.Println(string(body))

		w.WriteHeader(http.StatusNoContent)
	})
	err := http.ListenAndServe("127.0.0.1:9000", nil)
	log.Fatal(err)
}
