package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

var repoCmd = &cobra.Command{
	Use:   "repo",
	Short: "List and inspect repositories",
}

var repoListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List repositories",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repos, err := st.Repositories()
		if err != nil {
			return err
		}
		if jsonFlag {
			out := make([]store.Repository, len(repos))
			copy(out, repos)
			for i := range out {
				out[i].RcloneConfig = ""
			}
			return printJSON(out)
		}
		rows := make([][]string, 0, len(repos))
		for _, r := range repos {
			location := r.Path
			if remote := effectiveRemote(r); remote != "" && remote != "local" {
				location = remote + ":" + r.Path
			}
			rows = append(rows, []string{r.Name, shortID(r.ID), r.Type, location})
		}
		printTable([]string{"NAME", "ID", "TYPE", "LOCATION"}, rows)
		return nil
	},
}

var repoShowCmd = &cobra.Command{
	Use:   "show <repo>",
	Short: "Show one repository",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repo, err := st.Repository(args[0])
		if err != nil {
			return err
		}
		if jsonFlag {
			shown := repo
			shown.RcloneConfig = ""
			return printJSON(shown)
		}
		compression := repo.DefaultCompression
		if compression == "" {
			compression = "default"
		}
		connection := repo.ConnectionID
		if connection == "" {
			connection = "-"
		}
		rules := ignore.ParseRules(repo.ExcludeJSON)
		printKV([][2]string{
			{"Name", repo.Name},
			{"ID", repo.ID},
			{"Type", repo.Type},
			{"Remote", effectiveRemote(repo)},
			{"Path", repo.Path},
			{"Compression", compression},
			{"Connection", connection},
			{"Never back up", excludedEntriesText(rules)},
			{"Follow .gitignore", followAnswerText(rules.FollowGitignore)},
			{"Follow .stignore", followAnswerText(rules.FollowStignore)},
		})
		return nil
	},
}

func init() {
	repoCmd.AddCommand(repoListCmd, repoShowCmd)
}
