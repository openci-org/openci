package main

import (
	"log"
	"net/http"
)

func main() {
	http.HandleFunc("POST /functions/v1/github-webhook", func(w http.ResponseWriter, r *http.Request) {
		event := r.Header.Get("X-GitHub-Event")
		log.Println(event)

		w.WriteHeader(http.StatusNoContent)
	})
	err := http.ListenAndServe("127.0.0.1:9000", nil)
	log.Fatal(err)
}
