package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handlePullRequest(event *github.PullRequestEvent) {
	repo := event.GetRepo().GetFullName()
	action := event.GetAction()
	number := event.GetNumber()
	pr := event.GetPullRequest()
	base := pr.GetBase().GetRef()
	head := pr.GetHead().GetRef()
	sha := pr.GetHead().GetSHA()

	log.Println(repo, action, number, base, head, sha)
}
