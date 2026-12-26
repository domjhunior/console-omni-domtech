package main

import (
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

//go:embed Console_Omni_DomTech.ps1
var script []byte

const version = "7.1.5"

func scriptPath() (string, error) {
	sum := sha256.Sum256(script)
	name := "Console_Omni_DomTech-" + version + "-" + hex.EncodeToString(sum[:6]) + ".ps1"
	base := os.Getenv("ProgramData")
	if base == "" {
		base = os.TempDir()
	}
	dir := filepath.Join(base, "DomTech", "ConsoleOmni", "scripts")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		dir = os.TempDir()
	}
	path := filepath.Join(dir, name)
	content := append([]byte{0xEF, 0xBB, 0xBF}, script...)
	if existing, err := os.ReadFile(path); err == nil && string(existing) == string(content) {
		return path, nil
	}
	if err := os.WriteFile(path, content, 0o644); err != nil {
		return "", err
	}
	return path, nil
}

func main() {
	args := os.Args[1:]
	for _, arg := range args {
		switch strings.ToLower(arg) {
		case "--versao", "--version", "-v":
			fmt.Println("Console Omni DomTech", version)
			return
		case "--ajuda", "--help", "-h", "/?":
			fmt.Println("Console Omni DomTech", version)
			fmt.Println("Uso: Console_Omni_DomTech.exe [--diagnostico] [--extrair-script]")
			fmt.Println("Sem argumentos, abre o menu de bancada como administrador.")
			return
		}
	}

	path, err := scriptPath()
	if err != nil {
		fmt.Fprintln(os.Stderr, "Erro ao preparar o Console Omni DomTech:", err)
		os.Exit(1)
	}

	for _, arg := range args {
		if strings.EqualFold(arg, "--extrair-script") {
			fmt.Println(path)
			return
		}
	}

	powershell := filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	if _, err := os.Stat(powershell); err != nil {
		powershell = "powershell.exe"
	}
	psArgs := []string{"-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path}
	for _, arg := range args {
		if strings.EqualFold(arg, "--diagnostico") {
			psArgs = append(psArgs, "-DiagnosticoRapido")
		}
	}
	cmd := exec.Command(powershell, psArgs...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok {
			os.Exit(exitErr.ExitCode())
		}
		fmt.Fprintln(os.Stderr, "Erro ao iniciar o PowerShell:", err)
		os.Exit(1)
	}
}
