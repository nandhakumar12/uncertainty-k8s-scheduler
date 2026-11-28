package main

import (
	"os"

	"github.com/nandhakumar12/uncertainty-k8s-scheduler/go-scheduler-plugin/pkg/uks"
	"k8s.io/component-base/cli"
	"k8s.io/kubernetes/cmd/kube-scheduler/app"
)

func main() {
	command := app.NewSchedulerCommand(
		app.WithPlugin(uks.Name, uks.New),
	)
	os.Exit(cli.Run(command))
}
