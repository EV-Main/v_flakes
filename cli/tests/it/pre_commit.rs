use std::{fs, path::Path, process::Command, thread, time::Duration};

const SCRIPT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../git/pre-commit.rs");

fn git(dir: &Path, args: &[&str]) {
	let out = Command::new("git").args(args).current_dir(dir).output().unwrap();
	assert!(out.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&out.stderr));
}

/// `git commit -a` runs the hook against a temporary index it deletes on exit; the detached `sync-github` outlives it.
#[test]
fn detached_sync_reads_the_real_index_after_commit_a() {
	let dir = std::env::temp_dir().join(format!("vf_pre_commit_{}", std::process::id()));
	let _ = fs::remove_dir_all(&dir); // leftover of an aborted run with this pid
	fs::create_dir(&dir).unwrap();
	git(&dir, &["init", "-q"]);
	git(&dir, &["config", "user.email", "t@t"]);
	git(&dir, &["config", "user.name", "t"]);
	fs::write(dir.join("a.txt"), "1").unwrap();
	git(&dir, &["add", "a.txt"]);
	git(&dir, &["commit", "-q", "--no-verify", "-m", "init"]);

	let fake = dir.join(".git/fake_git_ops");
	fs::write(
		&fake,
		"#!/bin/sh\nexec 2>/dev/null\nuntil [ -e .git/go ]; do sleep 0.05; done\ngit ls-files > .git/seen\ntouch .git/done\n",
	)
	.unwrap();
	let hook = dir.join(".git/hooks/pre-commit");
	fs::write(
		&hook,
		format!("#!/bin/sh\nexec cargo -Zscript -q {SCRIPT} --pname t --cargo-root . --git-ops {}\n", fake.display()),
	)
	.unwrap();
	for f in [&fake, &hook] {
		assert!(Command::new("chmod").arg("+x").arg(f).status().unwrap().success());
	}

	fs::write(dir.join("a.txt"), "2").unwrap();
	git(&dir, &["commit", "-q", "-a", "-m", "edit"]);
	fs::write(dir.join(".git/go"), "").unwrap();
	for _ in 0..200 {
		if dir.join(".git/done").exists() {
			break;
		}
		thread::sleep(Duration::from_millis(50));
	}
	let seen = fs::read_to_string(dir.join(".git/seen")).expect("fake git_ops ran within 10s");
	fs::remove_dir_all(&dir).unwrap();
	assert_eq!(seen, "a.txt\n", "sync-github saw an empty index");
}
