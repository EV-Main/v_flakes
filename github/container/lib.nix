# The v_flakes container standard, exposed as `v_flakes.container`. A repo ships N
# containers, keyed by sub-variant ("" = the primary). Nothing in the repo names them:
# identity is its GitHub coordinates plus the key (`identify`), which the release
# workflow (workflow.nix) and the cluster's generator both derive.
let
  # k8s resource names are RFC1123 — no underscores (image refs allow them). The
  # one sanctioned translation from a container's name to its k8s identity;
  # everything downstream (Deployment/Service names, ImagePolicy names, secret
  # names `kubernetes-<k8sName>`) derives through here.
  k8sName = builtins.replaceStrings [ "_" ] [ "-" ];
  toLower = s: builtins.replaceStrings (stringToChars "ABCDEFGHIJKLMNOPQRSTUVWXYZ") (stringToChars "abcdefghijklmnopqrstuvwxyz") s;
  stringToChars = s: builtins.genList (i: builtins.substring i 1 s) (builtins.stringLength s);
  packageName = key: if key == "" then "container" else "container-${key}";

  # Set only by `implement`, so a container can't ship without its contract baked
  # into the image labels.
  ociLabels = c: {
    "ev.invest.contract.criticality" = c.criticality;
  } // (if c.port == null then { } else {
    "ev.invest.contract.port" = toString c.port;
    "ev.invest.contract.health-path" = c.healthPath;
  });

  # Every key `mkOne` reads. An unknown one is a typo, and a typo that is merely
  # ignored ships the default while the author reads their own line and believes
  # otherwise.
  known = [ "port" "healthPath" "entrypoint" "secretEnv" "criticality" "env" "mounts" "sqlite" "unreplicated" "settings" "contents" "imageEnv" "workingDir" "withCacert" "tag" ];
  # No default is truthful for these. Reported together, with what each is for:
  # failing on the first costs one round trip per key.
  # A worker that listens on nothing states it: `port = null; healthPath = null;`.
  required = {
    port = "TCP port the process listens on — the Service target and what the probes dial; null for a worker that listens on nothing";
    healthPath = "HTTP path answering 200 once the process is up, e.g. \"/health\"; null exactly when port is";
    entrypoint = "the image's ENTRYPOINT as a list, e.g. [ \"\${pkg}/bin/foo\" ]";
    secretEnv = "every key of its Secret the process reads (as env, or as the file the deploy mounts), { <KEY> = \"required\" | \"optional\"; } — { } when it reads none";
  };

  mkOne = pkgs: key: spec:
    let name = if key == "" then "\"\"" else key; in
    assert (
      let unknown = builtins.attrNames (builtins.removeAttrs spec known); in
      unknown == [ ] || throw "v_flakes container '${name}': unknown keys ${builtins.toJSON unknown} — known keys are ${builtins.toJSON known}"
    );
    assert (
      let missing = builtins.filter (k: !(spec ? ${k})) (builtins.attrNames required); in
      missing == [ ] || throw "v_flakes container '${name}' is missing:\n${pkgs.lib.concatMapStringsSep "\n" (k: "  ${k} — ${required.${k}}") missing}"
    );
    assert (
      (spec.port == null) == (spec.healthPath == null)
      || throw "v_flakes container '${name}': port and healthPath are null together or not at all — a probe needs a port, and a port with no probe is never proven up"
    );
    # What a mount holds is the app's to say: every sqlite file on it is replicated
    # and restored by the cluster, and `[ ]` states that nothing there must survive.
    assert (
      (spec.mounts or [ ]) == [ ] || spec ? sqlite
      || throw "v_flakes container '${name}' mounts ${builtins.toJSON spec.mounts} but has no `sqlite` — list every sqlite file on them that must survive a lost volume, or [ ] if none does"
    );
    assert (
      let
        mounts = spec.mounts or [ ];
        stray = builtins.filter (p: !(builtins.any (m: pkgs.lib.hasPrefix "${m}/" p) mounts)) (spec.sqlite or [ ]);
      in
      stray == [ ] || throw "v_flakes container '${name}': sqlite ${builtins.toJSON stray} not under any of mounts ${builtins.toJSON mounts}"
    );
    # `unreplicated`: paths (a file, or a directory and all under it) whose sqlite files are
    # lost with the volume — another program's, not in the WAL mode litestream needs.
    assert (
      let
        mounts = spec.mounts or [ ];
        paths = spec.unreplicated or [ ];
        stray = builtins.filter (p: !(builtins.any (m: pkgs.lib.hasPrefix "${m}/" p) mounts)) paths;
        replicated = builtins.filter (s: builtins.any (p: s == p || pkgs.lib.hasPrefix "${p}/" s) paths) (spec.sqlite or [ ]);
      in
      (stray == [ ] || throw "v_flakes container '${name}': unreplicated ${builtins.toJSON stray} not under any of mounts ${builtins.toJSON mounts}")
      && (replicated == [ ] || throw "v_flakes container '${name}': sqlite ${builtins.toJSON replicated} is also under `unreplicated`")
    );
    assert (
      let c = spec.criticality or "high"; in
      builtins.elem c [ "high" "normal" ] || throw "v_flakes container '${name}': criticality is \"${c}\", must be \"high\" or \"normal\" — it orders the cluster's reconcile chain"
    );
    assert (
      builtins.isAttrs spec.secretEnv && builtins.all (v: builtins.elem v [ "required" "optional" ]) (builtins.attrValues spec.secretEnv)
      || throw "v_flakes container '${name}': secretEnv is { <VAR> = \"required\" | \"optional\"; }"
    );
    # `settings`: the v_utils app's production config file. `pkg` is its CARGO_PKG_NAME, the
    # directory the app looks in under XDG_CONFIG_HOME; `values` is `config.toml`.
    assert (
      !(spec ? settings) || (builtins.attrNames spec.settings == [ "pkg" "values" ] && builtins.isString spec.settings.pkg && builtins.isAttrs spec.settings.values)
      || throw "v_flakes container '${name}': settings is { pkg = <CARGO_PKG_NAME>; values = { <config.toml> }; }"
    );
    let
      lib = pkgs.lib;
      contract = {
        inherit (spec) port healthPath secretEnv;
        criticality = spec.criticality or "high";
        env = spec.env or { };
        mounts = spec.mounts or [ ];
        sqlite = spec.sqlite or [ ];
        unreplicated = spec.unreplicated or [ ];
        settings = spec.settings or null;
      };
      withCacert = spec.withCacert or true;
      cacertEnv = lib.optional withCacert
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      # `nobody`, which is the uid `fakeNss` already defines — so nothing needs a
      # passwd entry invented for it, and anything calling getpwuid (Rust's
      # `dirs`, Node's `os.homedir()`) resolves instead of failing on an unknown
      # uid. Declared in the IMAGE rather than left to the deployment: a manifest
      # asserting `runAsNonRoot` against an image that says nothing is refused by
      # the kubelet, and the two disagreeing is worse than either alone.
      #
      # Every port in this standard's consumers is >1024, so there is nothing a
      # non-root process cannot bind. A container that writes to a mounted volume
      # needs that volume writable by 65534 — the mount is the deployment's to
      # arrange, not the image's.
      user = "65534:65534";
      image = pkgs.dockerTools.buildLayeredImage {
        name = packageName key;
        tag = spec.tag or "latest";
        contents = (spec.contents or [ ]) ++ [ pkgs.fakeNss ]
          ++ lib.optional withCacert pkgs.cacert;
        config = {
          Entrypoint = spec.entrypoint;
          Env = cacertEnv ++ (spec.imageEnv or [ ]);
          ExposedPorts = if spec.port == null then { } else { "${toString spec.port}/tcp" = { }; };
          Labels = ociLabels contract;
          User = user;
        } // lib.optionalAttrs (spec ? workingDir) { WorkingDir = spec.workingDir; };
      };
    in
    { inherit image contract; };
in
{
  inherit k8sName;

  # A repo's containers, by key, with what its coordinates make of them: `name` is the repo
  # (`<repo>-<key>` past the primary), `group` its owner; the image is `ghcr.io/<group>/<name>`.
  # Objects inside a namespace take `k8sName name`, objects wider than one (`policy`, the
  # Flux ImageRepository/ImagePolicy) also carry the group, the one thing that tells EV-Main's
  # site_conductor from EV-Estate's. workflow.nix pushes to the same path, from GITHUB_REPOSITORY.
  identify = { owner, repo }: containers:
    let group = toLower owner; in
    builtins.mapAttrs
      (key: c:
        let name = if key == "" then repo else "${repo}-${key}"; in
        {
          contract = c.contract // { inherit name group; };
          ref = "ghcr.io/${group}/${toLower name}";
          policy = "${group}-${k8sName (toLower name)}";
        })
      containers;

  # `implement` — a set of containers keyed by sub-variant ("" = the primary). A spec's keys
  # are `known` above, `required` of them named there too; anything else throws.
  # `env`/`mounts` describe runtime requirements for `toManifests`; secret env arrives via
  # the k8s Secret the cluster renders, never baked in, and `secretEnv` is every key of it the
  # process reads. `imageEnv` is the non-secret boot env. Returns `packages.container[-<key>]`
  # and `containers.<key> = { image; contract; }` (plain data the cluster reads).
  implement = { pkgs, containers }:
    let built = builtins.mapAttrs (mkOne pkgs) containers; in
    {
      containers = built;
      packages = pkgs.lib.mapAttrs' (key: c: pkgs.lib.nameValuePair (packageName key) c.image) built;
    };

  # contract + registry ref → k8s Deployment/Service (pure data; gitops adds
  # namespace/PVC/Ingress and serialises). `image` carries no tag — Flux
  # image-automation pins `:vX.Y.Z`.
  toManifests = { contract, image, tag ? "v0.0.0" }:
    assert contract.port != null
      || throw "v_flakes toManifests '${contract.name}': a worker (port = null) has no Service and no probe — its Deployment is the consumer's to write";
    let
      inherit (contract) name port healthPath env mounts;
      labels = { app = name; };
      probe = {
        httpGet = { path = healthPath; port = port; };
        initialDelaySeconds = 5;
        periodSeconds = 10;
      };
      containerEnv = builtins.attrValues (builtins.mapAttrs
        (n: value: { name = n; inherit value; })
        env);
      # images ship no /tmp, and anything writing scratch (a cache, a browser profile) needs one that dies with the pod
      volumeMounts = [{ name = "tmp"; mountPath = "/tmp"; }] ++ map (m: { name = "data"; mountPath = m; }) mounts;
      volumes = [{ name = "tmp"; emptyDir = { }; }] ++ (if mounts == [ ] then [ ] else [{
        name = "data";
        persistentVolumeClaim.claimName = "${name}-data";
      }]);
    in
    {
      deployment = {
        apiVersion = "apps/v1";
        kind = "Deployment";
        metadata = { inherit name; inherit labels; };
        spec = {
          replicas = 1;
          # a rollout that can't go Ready must announce itself fast — the
          # release-deprecator keys off ProgressDeadlineExceeded.
          progressDeadlineSeconds = 180;
          selector.matchLabels = labels;
          template = {
            metadata.labels = labels;
            spec = {
              containers = [{
                inherit name;
                image = "${image}:${tag}";
                ports = [{ containerPort = port; }];
                env = containerEnv;
                # optional: a container with no secret env (e.g. a static frontend)
                # still starts; a required-but-missing secret crashloops visibly.
                envFrom = [{ secretRef = { name = "kubernetes-${name}"; optional = true; }; }];
                livenessProbe = probe;
                readinessProbe = probe;
                volumeMounts = volumeMounts;
              }];
              inherit volumes;
            };
          };
        };
      };
      service = {
        apiVersion = "v1";
        kind = "Service";
        metadata = { inherit name; inherit labels; };
        spec = {
          selector = labels;
          ports = [{ port = port; targetPort = port; }];
        };
      };
    };
}
