package main

import "log"

type BuildRequest struct {
	DeliveryID     string
	RepositoryID   int64
	InstallationID int64
	Repository     string
}

type PushBuild struct {
	BuildRequest
	Branch  string
	HeadSHA string
}

type PullRequestBuild struct {
	BuildRequest
	BaseBranch string
	HeadBranch string
	HeadSHA    string
	PullNumber int
}

type ReleaseBuild struct {
	BuildRequest
	Tag       string
	ReleaseID int64
}

func handleBuild[T PushBuild | PullRequestBuild | ReleaseBuild](request T) {
	log.Printf("%+v", request)
}
