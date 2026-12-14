# Security

pulse-lab is a **teaching lab**. Some exercises are insecure on purpose (plain HTTP, a decrypted TLS capture, broken certificates), and they run only inside the lab's isolated container networks, on the lab's own synthetic traffic. Keys, certificates and passwords are generated on your machine by `./lab up` and are never committed.

Please don't expose the lab to a network or run it on a shared server.

If you find a real security problem (for example, the lab reaching outside its isolated networks, or something sensitive being committed), please report it privately with GitHub's **Report a vulnerability** button on the repository's **Security** tab, rather than in a public issue.
