#!/usr/bin/env -S cargo -Zscript -q
---cargo
[package]
edition = "2024"
---

//! Body of `.git/hooks/custom.sh`. Steps run in phases; steps of one phase run concurrently,
//! each one's output held until the phase ends so groups don't interleave.

use std::{
	env, fs,
	os::unix::process::CommandExt as _,
	path::{Path, PathBuf},
	process::{Command, ExitCode, Stdio},
	thread,
};

#[derive(Clone, Copy, Debug)]
enum Style {
	/// auto-fix, unfixable violations don't fail
	Format,
	/// auto-fix, unfixable violations fail
	FormatStrict,
	Assert,
}

#[derive(Debug)]
struct Config {
	pname: String,
	/// `./<dir>`, so it compares with the repo-root-relative `exclude_dirs`
	cargo_root: PathBuf,
	semver_checks: bool,
	tracey_check: bool,
	style: Option<Style>,
	module_flags: Vec<String>,
	exclude_dirs: Vec<String>,
	git_ops: Option<String>,
	codestyle_install: Option<String>,
	autoinherit: Option<String>,
}

impl Config {
	fn from_args() -> Self {
		let (mut pname, mut cargo_root) = (None, None);
		let (mut semver_checks, mut tracey_check) = (false, false);
		let (mut style_format, mut style_assert) = (false, false);
		let (mut module_flags, mut exclude_dirs) = (Vec::new(), Vec::new());
		let (mut git_ops, mut codestyle_install, mut autoinherit) = (None, None, None);
		let mut args = env::args().skip(1);
		while let Some(arg) = args.next() {
			let mut value = || args.next().unwrap_or_else(|| panic!("{arg} takes a value"));
			match arg.as_str() {
				"--pname" => pname = Some(value()),
				"--cargo-root" =>
					cargo_root = Some(match value().as_str() {
						"." => PathBuf::from("./"),
						d => Path::new(".").join(d),
					}),
				"--semver-checks" => semver_checks = true,
				"--tracey-check" => tracey_check = true,
				"--style-format" => style_format = true,
				"--style-assert" => style_assert = true,
				"--module-flags" => module_flags = value().split_whitespace().map(String::from).collect(),
				"--exclude-dir" => exclude_dirs.push(value()),
				"--git-ops" => git_ops = Some(value()),
				"--codestyle-install" => codestyle_install = Some(value()),
				"--autoinherit" => autoinherit = Some(value()),
				_ => panic!("unknown argument: {arg}"),
			}
		}
		let style = match (style_format, style_assert) {
			(true, true) => Some(Style::FormatStrict),
			(true, false) => Some(Style::Format),
			(false, true) => Some(Style::Assert),
			(false, false) => None,
		};
		Self {
			pname: pname.expect("--pname is always passed by pre_commit.nix"),
			cargo_root: cargo_root.expect("--cargo-root is always passed by pre_commit.nix"),
			semver_checks,
			tracey_check,
			style,
			module_flags,
			exclude_dirs,
			git_ops,
			codestyle_install,
			autoinherit,
		}
	}

	fn is_excluded(&self, path: &Path) -> bool {
		self.exclude_dirs.iter().any(|d| path.starts_with(Path::new(".").join(d)))
	}
}

/// Output of one step, printed whole when its phase ends.
#[derive(Debug, Default)]
struct Log(String);

impl Log {
	fn line(&mut self, s: impl AsRef<str>) {
		self.0.push_str(s.as_ref());
		self.0.push('\n');
	}

	/// Runs to completion, capturing stdout and stderr.
	fn run(&mut self, cmd: &mut Command) -> bool {
		let out = cmd.output().unwrap_or_else(|e| panic!("spawn {cmd:?}: {e}"));
		self.0.push_str(&String::from_utf8_lossy(&out.stdout));
		self.0.push_str(&String::from_utf8_lossy(&out.stderr));
		out.status.success()
	}

	/// Optional tools warn loudly (not silently no-op) when absent, so a missing
	/// `cargo install` isn't mistaken for a clean sort.
	fn require_tool(&mut self, name: &str, install: &str) -> bool {
		let found = env::var_os("PATH").is_some_and(|p| env::split_paths(&p).any(|d| d.join(name).is_file()));
		if !found {
			self.line(format!("⚠ pre-commit: {name} not installed — skipping its step (install: {install})"));
		}
		found
	}
}

type Step<'a> = Box<dyn FnOnce(&mut Log) -> bool + Send + 'a>;

/// Runs `steps` concurrently. Exits the hook if any failed, after printing all of them.
fn phase(steps: Vec<Step<'_>>) {
	let results: Vec<(Log, bool)> = thread::scope(|s| {
		let handles: Vec<_> = steps
			.into_iter()
			.map(|step| {
				s.spawn(|| {
					let mut log = Log::default();
					let ok = step(&mut log);
					(log, ok)
				})
			})
			.collect();
		handles.into_iter().map(|h| h.join().expect("steps don't panic")).collect()
	});
	let mut failed = false;
	for (log, ok) in results {
		print!("{}", log.0);
		failed |= !ok;
	}
	if failed {
		std::process::exit(1);
	}
}

fn walk(dir: &Path, cfg: &Config, out: &mut Vec<PathBuf>, keep: &dyn Fn(&Path) -> bool) {
	for entry in fs::read_dir(dir).unwrap_or_else(|e| panic!("read_dir {}: {e}", dir.display())) {
		let path = entry.expect("dir entry readable").path();
		let name = path.file_name().expect("read_dir entries have names").to_string_lossy();
		// `target/` holds generated sources; dot-dirs include `.claude/worktrees/`, other agents' checkouts
		if cfg.is_excluded(&path) || (path.is_dir() && (name == "target" || name.starts_with('.'))) {
			continue;
		}
		if path.is_dir() {
			walk(&path, cfg, out, keep);
		} else if keep(&path) {
			out.push(path);
		}
	}
}

fn copy_config(cfg: &Config, log: &mut Log) -> bool {
	let config = home().join(".config");
	let nix = config.join(format!("{}.nix", cfg.pname));
	let toml = config.join(format!("{}.toml", cfg.pname));
	let dir = config.join(&cfg.pname);
	let replace = |src: &Path, dest: &str| {
		match fs::remove_file(dest) {
			// fs::copy carries the store's read-only mode of a home-manager config over, which the next run can't overwrite
			Err(e) if e.kind() != std::io::ErrorKind::NotFound => panic!("remove {dest}: {e}"),
			_ => {}
		}
		fs::copy(src, dest).unwrap_or_else(|e| panic!("copy {} to {dest}: {e}", src.display()));
	};
	// .nix takes priority over .toml
	if nix.is_file() {
		log.line("Copying project's nix config to examples/");
		fs::create_dir_all("examples").expect("create examples/");
		replace(&nix, "examples/config.nix");
	} else if toml.is_file() || dir.is_dir() {
		log.line("Copying project's toml config to examples/");
		fs::create_dir_all("examples").expect("create examples/");
		if toml.is_file() {
			replace(&toml, "examples/config.toml");
		} else if !Path::new("examples/config").is_dir() && !log.run(Command::new("cp").arg("-r").arg(&dir).arg("examples/config")) {
			return false;
		}
	} else {
		return true;
	}
	if !log.run(Command::new("git").args(["add", "examples/"])) {
		log.line("Failed to copy project's config to examples");
		return false;
	}
	true
}

fn home() -> PathBuf {
	PathBuf::from(env::var_os("HOME").expect("HOME is set in a git hook"))
}

fn sort_manifests(cfg: &Config, log: &mut Log) -> bool {
	if log.require_tool("cargo-sort", "cargo install cargo-sort") {
		let mut sort_log = Log::default();
		if !sort_log.run(Command::new("cargo").args(["sort", "--workspace", "--grouped"]).current_dir(&cfg.cargo_root)) {
			log.0.push_str(&sort_log.0);
			return false;
		}
		let rewritten: Vec<&str> = sort_log
			.0
			.lines()
			.filter_map(|l| l.split_once("Cargo.toml for ")?.1.split_once(" has been rewritten").map(|(name, _)| name.trim_matches('"')))
			.collect();
		if !rewritten.is_empty() {
			log.line("# cargo-sorted:");
			for name in rewritten {
				log.line(format!("\trewrote Cargo.toml for \"{name}\""));
			}
		}
	}
	let workspace = fs::read_to_string(cfg.cargo_root.join("Cargo.toml"))
		.expect("guarded by Cargo.toml existing")
		.lines()
		.any(|l| l.starts_with("[workspace]"));
	if workspace && let Some(autoinherit) = &cfg.autoinherit {
		return log.run(Command::new(autoinherit).arg("autoinherit").current_dir(&cfg.cargo_root));
	}
	true
}

fn sort_derives(cfg: &Config, log: &mut Log) -> bool {
	if !log.require_tool("cargo-sort-derives", "nix profile install github:EV-Main/v_flakes#cargo-sort-derives") {
		return true;
	}
	// Upstream's cargo-sort-derives ignores unknown config keys, so an unpatched binary would
	// sort qualified derives mid-list, silently, while CI (which runs the patched build)
	// rejects it. Fail here instead, where the fix is obvious.
	if fs::read_to_string(cfg.cargo_root.join(".sort-derives.toml")).is_ok_and(|s| s.contains("qualified_last")) {
		let help = Command::new("cargo").args(["sort-derives", "--help"]).output().expect("spawn cargo sort-derives --help");
		if !String::from_utf8_lossy(&help.stdout).contains("--qualified-last") {
			log.line("pre-commit: .sort-derives.toml sets qualified_last but cargo-sort-derives on PATH does not support it");
			log.line("  install the patched build: nix profile install github:EV-Main/v_flakes#cargo-sort-derives");
			return false;
		}
	}
	if cfg.exclude_dirs.is_empty() {
		return log.run(Command::new("cargo").arg("sort-derives").current_dir(&cfg.cargo_root));
	}
	// sort-derives has no native --exclude flag
	let mut files = Vec::new();
	walk(&cfg.cargo_root, cfg, &mut files, &|p| p.extension().is_some_and(|e| e == "rs"));
	files.iter().all(|f| {
		let f = f.strip_prefix(&cfg.cargo_root).expect("walked from cargo_root");
		log.run(Command::new("cargo").args(["sort-derives", "--path"]).arg(f).current_dir(&cfg.cargo_root))
	})
}

/// Every `tests/*.rs` (and `tests/<dir>/main.rs`) is its own executable, relinked on each change to the crate. `autotests = false` opts a crate out.
/// Fails only on a commit that adds one to a crate that has another, so crates already split don't block unrelated commits.
fn test_binaries(cfg: &Config, log: &mut Log) -> bool {
	let out = Command::new("git")
		.args(["diff", "--name-only", "-z", "--cached", "--diff-filter=A"])
		.output()
		.expect("spawn git diff");
	assert!(out.status.success(), "git diff --cached: {}", String::from_utf8_lossy(&out.stderr));
	let added: Vec<PathBuf> = String::from_utf8(out.stdout)
		.expect("git paths are utf-8")
		.split_terminator('\0')
		.map(|l| Path::new(".").join(l))
		.collect();
	let mut manifests = Vec::new();
	walk(&cfg.cargo_root, cfg, &mut manifests, &|p| p.file_name().is_some_and(|n| n == "Cargo.toml"));
	let mut ok = true;
	for manifest in manifests {
		let tests = manifest.with_file_name("tests");
		let Ok(entries) = fs::read_dir(&tests) else { continue };
		if fs::read_to_string(&manifest)
			.expect("walked manifest readable")
			.lines()
			.any(|l| l.replace(' ', "") == "autotests=false")
		{
			continue;
		}
		let mut targets: Vec<PathBuf> = entries
			.map(|e| e.expect("dir entry readable").path())
			.filter_map(|p| match p.extension().is_some_and(|e| e == "rs") {
				true => Some(p),
				false => Some(p.join("main.rs")).filter(|m| m.is_file()),
			})
			.collect();
		if targets.len() < 2 {
			continue;
		}
		targets.sort();
		let new = targets.iter().any(|t| added.contains(t));
		let names: Vec<_> = targets.iter().map(|t| t.strip_prefix(&tests).expect("listed from tests/").display().to_string()).collect();
		log.line(format!(
			"{}{}: {} integration test binaries ({}). Move them into one, `tests/it/main.rs` declaring `mod <name>;` per file: https://matklad.github.io/2021/02/27/delete-cargo-integration-tests.html",
			if new { "" } else { "WARNING: " },
			tests.display(),
			targets.len(),
			names.join(", ")
		));
		ok &= !new;
	}
	ok
}

/// The hermetic build vendors from crates.io only, so a locked crate living outside the repo (a
/// `[patch.crates-io]` path override) is committed with crates.io's source and checksum, or not at all.
fn lock_sources(cfg: &Config, log: &mut Log) -> bool {
	let lock_path = cfg.cargo_root.join("Cargo.lock");
	let lock = fs::read_to_string(&lock_path).expect("staged, so on disk");
	let root = env::current_dir().expect("hooks run in the repo root");
	let mut ok = true;
	let mut blocks: Vec<String> = Vec::new();
	for (i, block) in lock.split("\n[[package]]\n").enumerate() {
		let field = |key: &str| block.lines().find_map(|l| l.strip_prefix(&format!("{key} = \""))?.strip_suffix('"'));
		if i == 0 || field("source").is_some() {
			blocks.push(block.to_owned());
			continue;
		}
		let (name, version) = (field("name").expect("every package is named"), field("version").expect("every package is versioned"));
		let pkgid = Command::new("cargo")
			.args(["pkgid", &format!("{name}@{version}")])
			.current_dir(&cfg.cargo_root)
			.output()
			.expect("spawn cargo pkgid");
		let stderr = String::from_utf8_lossy(&pkgid.stderr);
		// a registry or git crate of the same name and version makes the spec ambiguous; the lock block has no source, so it is the path one
		let pkgid = match pkgid.status.success() {
			true => String::from_utf8(pkgid.stdout).expect("pkgid is utf-8"),
			false => path_spec(&stderr).unwrap_or_else(|| panic!("cargo pkgid {name}@{version}: {stderr}")),
		};
		let dir = pkgid
			.strip_prefix("path+file://")
			.and_then(|p| p.split('#').next())
			.unwrap_or_else(|| panic!("a sourceless package is a path one: {pkgid}"));
		if Path::new(dir).starts_with(&root) {
			blocks.push(block.to_owned());
			continue;
		}
		let n = name.to_ascii_lowercase();
		let prefix = match n.len() {
			1 => "1".to_owned(),
			2 => "2".to_owned(),
			3 => format!("3/{}", &n[..1]),
			_ => format!("{}/{}", &n[..2], &n[2..4]),
		};
		let index = Command::new("curl")
			.args(["-sf", "-A", "v_flakes pre-commit (https://github.com/EV-Main/v_flakes)"])
			.arg(format!("https://index.crates.io/{prefix}/{n}"))
			.output()
			.expect("spawn curl");
		let cksum = match index.status.code() {
			Some(0) => String::from_utf8_lossy(&index.stdout)
				.lines()
				.find(|l| l.contains(&format!("\"vers\":\"{version}\"")))
				.map(|l| l.split("\"cksum\":\"").nth(1).expect("an index entry has a cksum")[..64].to_owned()),
			Some(22) => None, // curl -f: an HTTP error, here the crate's 404
			_ => {
				log.line(format!("Cargo.lock: index.crates.io unreachable for {name}: {}", String::from_utf8_lossy(&index.stderr)));
				ok = false;
				blocks.push(block.to_owned());
				continue;
			}
		};
		let Some(cksum) = cksum else {
			log.line(format!(
				"Cargo.lock: {name} {version} is locked from {dir}, and crates.io has no {name} {version}: publish it before committing a lock on it"
			));
			ok = false;
			blocks.push(block.to_owned());
			continue;
		};
		log.line(format!("Cargo.lock: {name} {version} committed from crates.io, not from {dir}"));
		blocks.push(block.replacen(
			&format!("version = \"{version}\""),
			&format!("version = \"{version}\"\nsource = \"registry+https://github.com/rust-lang/crates.io-index\"\nchecksum = \"{cksum}\""),
			1,
		));
	}
	let fixed = blocks.join("\n[[package]]\n");
	if fixed != lock {
		fs::write(&lock_path, fixed).expect("write Cargo.lock");
		ok &= log.run(Command::new("git").arg("add").arg(&lock_path));
	}
	ok
}

/// The one `path+file://` spec of cargo's "re-run with one of the following specifications" list.
fn path_spec(pkgid_stderr: &str) -> Option<String> {
	let mut specs = pkgid_stderr.lines().map(str::trim).filter(|l| l.starts_with("path+file://"));
	let spec = specs.next()?;
	specs.next().is_none().then(|| spec.to_owned())
}

fn patched_manifests(cfg: &Config) {
	let mut manifests = Vec::new();
	walk(Path::new("."), cfg, &mut manifests, &|p| {
		p.file_name().is_some_and(|n| n == "Cargo.toml") && fs::read_to_string(p).is_ok_and(|s| s.lines().any(|l| l.starts_with("[patch.crates-io]")))
	});
	if !manifests.is_empty() {
		println!("WARNING: [patch.crates-io] section present in:");
		for m in manifests {
			println!("\t{}", m.strip_prefix("./").expect("walked from .").display());
		}
	}
}

fn codestyle(cfg: &Config, style: Style, path: &std::ffi::OsStr) -> bool {
	let action = match style {
		Style::Format | Style::FormatStrict => "format",
		Style::Assert => "assert",
	};
	let mut cmd = Command::new("codestyle");
	cmd.env("PATH", path);
	for d in &cfg.exclude_dirs {
		cmd.args(["--exclude", d]); // a top-level arg, so before the `rust` subcommand
	}
	cmd.arg("rust").args(&cfg.module_flags).arg(action).arg(&cfg.cargo_root);
	let target = match cfg.exclude_dirs.is_empty() {
		true => cfg.cargo_root.display().to_string(),
		false => format!("{} (excluding: {})", cfg.cargo_root.display(), cfg.exclude_dirs.join(", ")),
	};
	println!("Running: codestyle {action} {target}");
	let ok = cmd.status().expect("spawn codestyle").success();
	match style {
		Style::Format => true,
		Style::FormatStrict | Style::Assert if !ok => {
			println!("codestyle: unfixable violations found");
			false
		}
		_ => true,
	}
}

fn main() -> ExitCode {
	let cfg = Config::from_args();
	let origin = PathBuf::from(env::var_os("V_FLAKES_HOOK_ORIGIN").expect("git/hook-tree.sh sets it")); // the checkout; cwd is the hook tree

	if let Some(git_ops) = &cfg.git_ops {
		// detached: network-bound and unrelated to what is being committed. Own process group,
		// so ^C on the commit doesn't take it down; null stdin, as a background job reading the
		// tty hangs on SIGTTIN. stderr is its only channel.
		Command::new(git_ops)
			.arg("sync-github")
			.stdin(Stdio::null())
			.stdout(Stdio::null())
			.current_dir(&origin)
			.env_remove("GIT_INDEX_FILE") // `commit -a`'s temporary index is deleted before the sync reads it: an empty index closes every todo issue
			.process_group(0)
			.spawn()
			.expect("spawn github sync");
	}

	// codestyle_install puts ~/.cargo/bin on its own PATH; codestyle is then run from there
	let mut path = env::var_os("PATH").expect("PATH is set in a git hook");
	if cfg.codestyle_install.is_some() {
		let mut dirs: Vec<PathBuf> = env::split_paths(&path).collect();
		let cargo_bin = home().join(".cargo/bin");
		if !dirs.contains(&cargo_bin) {
			dirs.push(cargo_bin);
		}
		path = env::join_paths(dirs).expect("PATH entries came from PATH");
	}

	let rust = cfg.cargo_root.join("Cargo.toml").is_file();
	let mut staged = Vec::new();
	let mut steps: Vec<Step> = vec![Box::new(|log| copy_config(&cfg, log))];
	if rust {
		patched_manifests(&cfg);
		let out = Command::new("git")
			.args(["diff", "--name-only", "-z", "--cached", "--diff-filter=ACMR"])
			.output()
			.expect("spawn git diff");
		assert!(out.status.success(), "git diff --cached: {}", String::from_utf8_lossy(&out.stderr));
		staged = String::from_utf8(out.stdout).expect("git paths are utf-8").split_terminator('\0').map(String::from).collect();
		// mutators split by the files they write, so no two steps touch the same file
		steps.push(Box::new(|log| sort_manifests(&cfg, log)));
		steps.push(Box::new(|log| sort_derives(&cfg, log)));
		if let (Some(_), Some(install)) = (cfg.style, &cfg.codestyle_install) {
			steps.push(Box::new(|log| log.run(Command::new("bash").args(["-c", install]))));
		}
	}
	phase(steps);

	let mut steps: Vec<Step> = Vec::new();
	if rust {
		// idea is: if all these functions are ran on every commit, then the only files impacted will be those with changes yet to be committed; hence if tool affects something outside of staged, it was outside of the scope meant to be committed anyways.
		if !staged.is_empty() {
			assert!(
				Command::new("git")
					.args(["--literal-pathspecs", "add", "--"])
					.args(&staged)
					.status()
					.expect("spawn git add")
					.success(),
				"re-staging staged files"
			);
		}
		// alone: it rewrites *.rs, which the checks below read
		if let Some(style) = cfg.style
			&& !codestyle(&cfg, style, &path)
		{
			return ExitCode::FAILURE;
		}
		steps.push(Box::new(|log| test_binaries(&cfg, log)));
		if staged.iter().any(|s| Path::new(".").join(s) == cfg.cargo_root.join("Cargo.lock")) {
			steps.push(Box::new(|log| lock_sources(&cfg, log)));
		}
		if cfg.semver_checks {
			steps.push(Box::new(|log| {
				!log.require_tool("cargo-semver-checks", "cargo install cargo-semver-checks") || log.run(Command::new("cargo").arg("semver-checks").current_dir(&cfg.cargo_root))
			}));
		}
		if cfg.tracey_check {
			steps.push(Box::new(|log| {
				if !Path::new(".config/tracey/config.styx").is_file() {
					return true;
				}
				let staged_rules_bumped = log.run(Command::new("tracey").arg("pre-commit"));
				let out = Command::new("tracey").args(["query", "validate"]).output().expect("spawn tracey");
				let report = String::from_utf8_lossy(&out.stdout);
				log.0.push_str(&report);
				log.0.push_str(&String::from_utf8_lossy(&out.stderr));
				staged_rules_bumped && out.status.success() && !report.contains('✗') // tracey 1.3 `query validate` exits 0 on validation errors
			}));
		}
	}
	phase(steps);

	// commit message text file, if one was left
	if let Err(e) = fs::remove_file(origin.join("commit"))
		&& e.kind() != std::io::ErrorKind::NotFound
	{
		panic!("rm commit: {e}");
	}
	println!("Ran custom pre-commit hooks");
	ExitCode::SUCCESS
}

#[cfg(test)]
mod tests {
	use super::path_spec;

	#[test]
	fn same_name_and_version_in_registry_and_path() {
		let stderr = "error: specification `domain@0.1.0` is ambiguous\nhelp: re-run this command with one of the following specifications\n  path+file:///repo/domain#0.1.0\n  git+https://github.com/EV-Main/concierge.git?rev=eb3af41#domain@0.1.0\n";
		assert_eq!(path_spec(stderr).as_deref(), Some("path+file:///repo/domain#0.1.0"));
	}

	#[test]
	fn two_path_candidates_stay_ambiguous() {
		assert_eq!(path_spec("  path+file:///a#0.1.0\n  path+file:///b#0.1.0\n"), None);
	}
}
