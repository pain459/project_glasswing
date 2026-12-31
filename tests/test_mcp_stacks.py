import json
import os
import subprocess
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]


def compose_config_files(files: list[Path], extra_env: dict[str, str]) -> dict:
    for compose in files:
        if not compose.exists():
            raise AssertionError(f"missing Compose file: {compose}")
    env = os.environ | {"GLASSWING_TZ": "Asia/Kolkata"} | extra_env
    compose_args = [argument for compose in files for argument in ("-f", str(compose))]
    result = subprocess.run(
        ["docker", "compose", *compose_args, "config", "--format", "json"],
        cwd=REPO,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        raise AssertionError(result.stderr)
    return json.loads(result.stdout)


def compose_config(stack: str, extra_env: dict[str, str]) -> dict:
    return compose_config_files([REPO / "stacks" / stack / "compose.yaml"], extra_env)


class MCPStackTests(unittest.TestCase):
    def test_open_notebook_mcp_stack(self) -> None:
        config = compose_config(
            "open-notebook-mcp", {"OPEN_NOTEBOOK_PASSWORD": "test-password"}
        )
        self.assertEqual(config["name"], "glasswing-open-notebook-mcp")
        self.assertEqual(set(config["services"]), {"open-notebook-mcp"})

        service = config["services"]["open-notebook-mcp"]
        self.assertNotIn("container_name", service)
        self.assertEqual(
            service["ports"],
            [
                {
                    "mode": "ingress",
                    "target": 8000,
                    "published": "8001",
                    "protocol": "tcp",
                    "host_ip": "127.0.0.1",
                }
            ],
        )
        self.assertIn("glasswing", service["networks"])
        self.assertEqual(service["environment"]["OPEN_NOTEBOOK_URL"], "http://open_notebook:5055")
        self.assertIn("127.0.0.1:8001", service["environment"]["MCP_ALLOWED_HOSTS"])

        dockerfile = (REPO / "stacks" / "open-notebook-mcp" / "Dockerfile").read_text()
        self.assertIn("HEALTHCHECK", dockerfile)
        self.assertIn('"mcp==1.30.0"', dockerfile)
        self.assertIn('"open-notebook-mcp==0.3.0"', dockerfile)

    def test_steel_mcp_stack(self) -> None:
        config = compose_config("steel-mcp", {})
        self.assertEqual(config["name"], "glasswing-steel-mcp")
        self.assertEqual(set(config["services"]), {"steel-mcp"})

        service = config["services"]["steel-mcp"]
        self.assertNotIn("container_name", service)
        self.assertEqual(
            service["ports"],
            [
                {
                    "mode": "ingress",
                    "target": 8000,
                    "published": "8002",
                    "protocol": "tcp",
                    "host_ip": "127.0.0.1",
                }
            ],
        )
        self.assertIn("glasswing", service["networks"])
        self.assertEqual(service["environment"]["STEEL_LOCAL"], "true")
        self.assertEqual(service["environment"]["STEEL_BASE_URL"], "http://steel:3000")
        self.assertEqual(service["environment"]["STEEL_CONNECT_URL"], "ws://steel:3000")

        dockerfile = (REPO / "stacks" / "steel-mcp" / "Dockerfile").read_text()
        self.assertIn("f28a17571b10053e3df5e4bbbc4d3bc30f58ba39", dockerfile)
        self.assertIn('"supergateway@4.2.1"', dockerfile)
        self.assertIn("--outputTransport streamableHttp", dockerfile)
        self.assertIn("--stateful", dockerfile)
        self.assertIn("--healthEndpoint /healthz", dockerfile)
        self.assertIn("HEALTHCHECK", dockerfile)

    def test_serena_stack(self) -> None:
        config = compose_config("serena", {"GLASSWING_HOST_IP": "192.168.68.62"})
        self.assertEqual(config["name"], "glasswing-serena")
        self.assertEqual(set(config["services"]), {"init-permissions", "serena"})

        init = config["services"]["init-permissions"]
        self.assertEqual(init["user"], "root")
        init_command = " ".join(init["command"])
        self.assertIn("grep -q '^projects:'", init_command)
        self.assertIn("cp /bootstrap/serena_config.yml", init_command)
        self.assertIn("serena_config.yml.pre-v2", init_command)
        self.assertIn("projects: []", init_command)
        self.assertIn("chmod 600", init_command)
        init_volumes = {volume["target"]: volume for volume in init["volumes"]}
        self.assertTrue(init_volumes["/bootstrap/serena_config.yml"]["read_only"])

        service = config["services"]["serena"]
        self.assertEqual(
            service["image"],
            "glasswing/serena:2.1.1-node22",
        )
        self.assertIn("build", service)
        self.assertEqual(service["user"], "1000:1000")
        self.assertEqual(service["depends_on"]["init-permissions"]["condition"], "service_completed_successfully")
        self.assertEqual(
            {(port["host_ip"], port["published"], port["target"]) for port in service["ports"]},
            {("127.0.0.1", "9121", 9121), ("192.168.68.62", "24282", 24282)},
        )

        volumes = {volume["target"]: volume for volume in service["volumes"]}
        self.assertEqual(volumes["/workspaces/serena/config"]["type"], "volume")
        self.assertNotIn("/workspaces/serena/config/serena_config.yml", volumes)
        self.assertNotIn(":latest", service["image"])

        dockerfile = (REPO / "stacks" / "serena" / "Dockerfile").read_text()
        self.assertIn(
            "ghcr.io/oraios/serena@sha256:0b0ff857c2eca5094aa3b4f406e58ba3cacf647b20d237adcfbbeadffc14cd65",
            dockerfile,
        )
        self.assertIn("/usr/local/bin/node", dockerfile)
        self.assertIn("/usr/local/bin/uvx", dockerfile)
        self.assertIn("useradd --uid 1000", dockerfile)
        self.assertIn("NPM_CONFIG_CACHE=/tmp/npm-cache", dockerfile)
        self.assertIn("UV_CACHE_DIR=/tmp/uv-cache", dockerfile)
        self.assertIn("UV_PYTHON_INSTALL_DIR=/tmp/uv-python", dockerfile)
        self.assertIn("UV_TOOL_DIR=/tmp/uv-tools", dockerfile)

        project_config = (REPO / ".serena" / "project.yml").read_text()
        self.assertIn("language_servers:", project_config)
        self.assertIn("- python", project_config)
        self.assertIn("- bash", project_config)

        serena_config = (stack := REPO / "stacks" / "serena" / "config" / "serena_config.yml").read_text()
        self.assertIn("projects: []", serena_config, f"missing required projects key in {stack}")

    def test_serena_override(self) -> None:
        stack = REPO / "stacks" / "serena"
        # The override is generated from repos.env by pre-up.sh; verify the
        # committed repos.env.example drives the expected active project mount.
        repos_example = (stack / "repos.env.example").read_text()
        self.assertIn("/workspace/project_glasswing", repos_example)
        # The generated override should set --project and the volume mount.
        override = (stack / "compose.override.yaml").read_text()
        self.assertIn("--project", override)
        self.assertIn("/workspace/project_glasswing", override)

    def test_containerized_opencode_removed(self) -> None:
        self.assertFalse(
            (REPO / "stacks" / "opencode" / "compose.yaml").exists(),
            "the host-installed OpenCode must be the only OpenCode runtime",
        )

        homepage = (REPO / "stacks" / "homepage" / "config" / "services.yaml").read_text()
        self.assertNotIn("- OpenCode:", homepage)
        self.assertNotIn("- Serena:", homepage)
        self.assertNotIn("192.168.68.62:3019", homepage)

        preflight = (REPO / "scripts" / "ai-preflight.sh").read_text()
        self.assertNotIn("OPENCODE_CONTAINER", preflight)
        self.assertNotIn('docker exec "$OPENCODE_CONTAINER"', preflight)
        self.assertIn("OPENCODE_BIN", preflight)

    def test_active_docs_describe_host_opencode(self) -> None:
        active_docs = [
            "README.md",
            "REBUILD.md",
            "DR_RUNBOOK.md",
            "MAINTENANCE.md",
            "stacks/infisical-plan.md",
            "stacks/ninfer/README.md",
        ]
        obsolete = (":3019", "STACK=opencode", "stacks/opencode", "glasswing-opencode")
        failures = []
        for relative in active_docs:
            text = (REPO / relative).read_text()
            for line_number, line in enumerate(text.splitlines(), 1):
                if any(marker in line for marker in obsolete):
                    failures.append(f"{relative}:{line_number}: {line.strip()}")
        self.assertEqual([], failures, "obsolete OpenCode deployment references:\n" + "\n".join(failures))

        readme = (REPO / "README.md").read_text()
        for endpoint in ("127.0.0.1:8001", "127.0.0.1:8002", "127.0.0.1:9121"):
            self.assertIn(endpoint, readme)
        self.assertIn("host-installed OpenCode", readme)

        example = json.loads((REPO / "config" / "opencode" / "opencode.example.json").read_text())
        # The default model changes as models are added and retired; assert the
        # invariant (a glasswing-routed model that the provider actually defines)
        # rather than a specific ID, so this test does not break on every switch.
        default_model = example["model"]
        self.assertTrue(
            default_model.startswith("glasswing/"),
            f"default model must route through the agentgateway provider, got {default_model}",
        )
        self.assertIn(
            default_model.split("/", 1)[1],
            example["providers"]["glasswing"]["models"],
            f"default model {default_model} is not defined under the glasswing provider",
        )
        self.assertEqual(
            example["providers"]["glasswing"]["settings"]["baseURL"],
            "http://192.168.68.62:30105/v1",
        )
        self.assertEqual(
            example["providers"]["glasswing"]["package"],
            "@opencode/ai/providers/openai-compatible",
        )
        # agentgateway is the canonical path to a NInfer model. A direct
        # `ninfer` provider would bypass the gateway and duplicate the route.
        self.assertNotIn("ninfer", example["providers"])
        self.assertNotIn("ollama", example["providers"])
        mcp_urls = {name: value["url"] for name, value in example["mcp"].items()}
        self.assertIn("open-notebook", mcp_urls)
        self.assertIn("serena", mcp_urls)
        self.assertIn("searxng", mcp_urls)

    def test_mcp_lifecycle_targets_run_protocol_hooks(self) -> None:
        makefile = (REPO / "Makefile").read_text()
        rebuild = makefile.split("rebuild:", 1)[1].split("\nrestart:", 1)[0]
        restart = makefile.split("restart:", 1)[1].split("\nlogs:", 1)[0]
        for recipe in (rebuild, restart):
            self.assertIn("$(POST_UP_HOOK)", recipe)
            self.assertIn("--wait --wait-timeout 180", recipe)

        aggregate = makefile.split("mcp-preflight:", 1)[1].split("\n\n", 1)[0]
        self.assertIn("status=0", aggregate)
        self.assertEqual(aggregate.count("|| status=1"), 4)


if __name__ == "__main__":
    unittest.main()
