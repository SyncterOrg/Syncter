package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"charm.land/lipgloss/v2"
	"github.com/spf13/cobra"
)

var (
	installDir   string
	installForce bool
)

var installCmd = &cobra.Command{
	Use:   "install",
	Short: "Link the syncter binary into a PATH directory",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		exe, err := os.Executable()
		if err != nil {
			return fmt.Errorf("locate this executable: %w", err)
		}
		if runtime.GOOS == "windows" {
			fmt.Printf("Add this folder to PATH: %s\n", filepath.Dir(exe))
			return nil
		}
		exe, err = filepath.EvalSymlinks(exe)
		if err != nil {
			return fmt.Errorf("resolve this executable: %w", err)
		}
		if temporaryCopy(exe) {
			return errors.New("this copy of Syncter runs from a disk image or a temporary folder, and the link would soon break; move Syncter to Applications, open it from there, then run install again")
		}

		dir := installDir
		switch {
		case dir != "":
		case directoryWritable("/usr/local/bin"):
			dir = "/usr/local/bin"
		default:
			home, err := os.UserHomeDir()
			if err != nil {
				return fmt.Errorf("home directory: %w", err)
			}
			dir = filepath.Join(home, ".local/bin")
			if err := os.MkdirAll(dir, 0o755); err != nil {
				return fmt.Errorf("create %s: %w", dir, err)
			}
		}

		target := filepath.Join(dir, "syncter")
		if fi, err := os.Lstat(target); err == nil {
			if fi.Mode()&os.ModeSymlink != 0 {
				if link, linkErr := os.Readlink(target); linkErr == nil && link == exe {
					if jsonFlag {
						return printJSON(map[string]any{
							"path":             target,
							"alreadyInstalled": true,
						})
					}
					lipgloss.Println(okStyle.Render("already installed"))
					return nil
				}
			}
			if !installForce {
				return fmt.Errorf("%s exists; pass --force to replace", target)
			}
			if err := os.Remove(target); err != nil {
				return fmt.Errorf("replace %s: %w", target, err)
			}
		}
		if err := os.Symlink(exe, target); err != nil {
			return fmt.Errorf("link %s: %w", target, err)
		}
		if jsonFlag {
			return printJSON(map[string]string{"path": target, "target": exe})
		}
		lipgloss.Println(okStyle.Render(fmt.Sprintf("linked %s -> %s", target, exe)))
		if !dirOnPath(dir) {
			lipgloss.Println(dimStyle.Render("add " + dir + " to PATH"))
		}
		return nil
	},
}

// temporaryCopy reports whether exe is in a place that goes away: a mounted disk
// image, or the folder macOS runs a freshly downloaded app from.
func temporaryCopy(exe string) bool {
	if strings.Contains(exe, "/AppTranslocation/") {
		return true
	}
	return strings.HasPrefix(exe, "/Volumes/") && !directoryWritable(filepath.Dir(exe))
}

// directoryWritable reports whether dir exists and accepts a temp file.
func directoryWritable(dir string) bool {
	fi, err := os.Stat(dir)
	if err != nil || !fi.IsDir() {
		return false
	}
	f, err := os.CreateTemp(dir, ".syncter-write-test-*")
	if err != nil {
		return false
	}
	name := f.Name()
	_ = f.Close()
	_ = os.Remove(name)
	return true
}

// dirOnPath reports whether dir appears in $PATH.
func dirOnPath(dir string) bool {
	for _, entry := range strings.Split(os.Getenv("PATH"), string(os.PathListSeparator)) {
		if entry == dir {
			return true
		}
	}
	return false
}

func init() {
	installCmd.Flags().StringVar(&installDir, "dir", "", "directory to link the binary into (default: a writable PATH directory)")
	installCmd.Flags().BoolVar(&installForce, "force", false, "replace an existing file at the target")
}
