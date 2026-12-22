"""Single IPv4 TCP connect with a recorded unique client source port."""
import json
import socket
import sys


def main():
    target, expected = sys.argv[1:]
    if expected not in {"connected", "timeout"}:
        raise ValueError("invalid expected probe result")
    socket.inet_aton(target)
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as client:
        client.settimeout(4)
        client.bind(("0.0.0.0", 0))
        source_port = client.getsockname()[1]
        try:
            client.connect((target, 8080))
            outcome = "connected"
        except socket.timeout:
            outcome = "timeout"
        # Refusal, DNS failure, exec failure and other errors are not a policy deny.
        print(json.dumps({"target_ip": target, "target_port": 8080,
                          "source_port": source_port, "outcome": outcome}))
        if outcome != expected:
            raise SystemExit("unexpected TCP connectivity")


if __name__ == "__main__":
    main()
