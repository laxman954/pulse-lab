# Contributing

Thank you for helping. pulse-lab is teaching material that matches published videos, so it changes carefully.

**Welcome:**
- Bug reports: something fails on your machine, a command in the guide doesn't match, a typo. Use the issue template and include `./lab doctor`.
- Fixes for those bugs, as pull requests.
- Notes on how it runs on your platform (especially Windows and Linux), including what you had to change.

**Please ask first (open an issue)** before larger changes such as new exercises or components: the lab's names, addresses and exercises must keep matching the videos.

**For a pull request:**
1. Keep Part 1's names, addresses and exercise names unchanged.
2. Every exercise keeps its shape: what it **proves**, what it **cannot prove**, break → evidence (checked) → fix → confirm.
3. Run `./lab verify` and the exercises you touched (`./lab ex NAME`); for wider changes run `./lab test`. Say in the pull request what you ran and the result.
4. No real names, addresses, keys or personal details: the lab uses only documentation and private address ranges and generates its secrets on each machine.

By contributing, you agree your contribution is released under the repository's MIT licence.
