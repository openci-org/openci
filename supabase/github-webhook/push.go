package main

import (
	"log"
	"strings"

	"github.com/google/go-github/v94/github"
)

func handlePush(event *github.PushEvent) {
	if event.GetDeleted() {
		log.Println("Skipping deleted ref:", event.GetRef())
		return
	}

	branch, ok := strings.CutPrefix(event.GetRef(), "refs/heads/")
	if !ok || branch == "" {
		return
	}

	repo := event.GetRepo().GetFullName()
	sha := event.GetAfter()

	request := BuildRequest{
		Repository: repo,
		Branch:     branch,
		HeadSHA:    sha,
	}
	log.Printf("%+v", request)
}
