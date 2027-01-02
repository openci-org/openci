package main

import (
	"log"
	"net/http"
	"os"
	"strings"

	"github.com/google/go-github/v94/github"
)

func main() {
	secret := os.Getenv("GITHUB_WEBHOOK_SECRET")
	if secret == "" {
		log.Fatal("GITHUB_WEBHOOK_SECRET is required")
	}

	http.HandleFunc("POST /functions/v1/github-webhook", func(w http.ResponseWriter, r *http.Request) {
		signature := r.Header.Get(github.SHA256SignatureHeader)
		if !strings.HasPrefix(signature, "sha256=") {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		body, err := github.ValidatePayload(r, []byte(secret))
		if err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		event, err := github.ParseWebHook(github.WebHookType(r), body)
		if err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}

		switch e := event.(type) {
		case *github.PushEvent:
			handlePush(e)
		case *github.PullRequestEvent:
			handlePullRequest(e)
		case *github.ReleaseEvent:
			handleRelease(e)
		default:
			log.Printf("%T", event)
		}

		w.WriteHeader(http.StatusNoContent)
	})
	err := http.ListenAndServe("127.0.0.1:9000", nil)
	log.Fatal(err)
}

func handlePush(event *github.PushEvent) {
	log.Println("Push:", event.GetRef())
}

func handlePullRequest(event *github.PullRequestEvent) {
	log.Println("PR:", event.GetAction())
}

func handleRelease(event *github.ReleaseEvent) {
	log.Println("Release:", event.GetAction())
}
