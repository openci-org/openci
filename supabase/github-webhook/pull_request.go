package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handlePullRequest(event *github.PullRequestEvent, deliveryID string) {
	repo := event.GetRepo().GetFullName()
	action := event.GetAction()
	number := event.GetNumber()

	switch action {
	case "opened", "reopened", "synchronize", "edited":
		pr := event.GetPullRequest()
		base := pr.GetBase().GetRef()
		if action == "edited" {
			changes := event.GetChanges()
			previousBase := changes.GetBase().GetRef().GetFrom()
			if previousBase == "" || base == "" || previousBase == base {
				if changes.GetTitle() != nil || changes.GetBody() != nil {
					log.Println(repo, number, "Skipping PR edit: title or description changed")
				} else {
					log.Println(repo, number, "Skipping PR edit: no base branch change detected")
				}
				return
			}
		}

		head := pr.GetHead().GetRef()
		sha := pr.GetHead().GetSHA()

		request := PullRequestBuild{
			BuildRequest: BuildRequest{
				DeliveryID:     deliveryID,
				RepositoryID:   event.GetRepo().GetID(),
				InstallationID: event.GetInstallation().GetID(),
				Repository:     repo,
			},
			BaseBranch: base,
			HeadBranch: head,
			HeadSHA:    sha,
			PullNumber: number,
		}
		handleBuild(request)
	case "closed":
		log.Println(repo, action, number)
	}
}
