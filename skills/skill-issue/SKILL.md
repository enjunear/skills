---
name: skill-issue
description: File a GitHub issue on enjunear/skills for a defect in one of its skills. Use this skill when the footer of a skill points here and the instructions of that skill fail or need a workaround.
---

# skill-issue — report a defect in a skill

A **skill issue** is a defect in the text of a skill.
The instructions fail when you do them as written.
Or, they work only after you find a workaround that the skill does not give.

The repository is public at https://github.com/enjunear/skills.
Each report is public.

## 1. Find the cause

Report a skill issue only if a new agent gets the same failure on a serviceable system.
These conditions are skill issues:

- The skill gives a command, flag, field or endpoint that does not exist.
- The skill gives a command that does not operate as the skill tells.
- A step is missing, in the wrong sequence, or in conflict with a different step.
- The completion check of a step does not show if the step is complete.
- A time value in the skill is always incorrect. For example, a fixed wait is always too short.

These conditions are not skill issues:

- A service outage or an HTTP 5xx error.
- An expired token or missing permissions.
- A rate limit or a network failure.
- A tool that the user did not install.

Time values have a tolerance.
If a command is slow or fails one time, and then operates correctly, do not report it.
If you cannot find the cause, do the step again one time.
Report the issue only if the same failure occurs again.

## 2. Get consent from the user

Tell the user which skill failed and how.
Ask the user if you can file a public issue about the failure.
Continue only if the user gives an explicit "yes".
If the user does not give consent, stop and do not write a report.

## 3. Write the report

Write the report in a scratch file.
Use these parts:

- **Title**: `<skill>: <failure>`. Use a maximum of 70 characters.
- **What I did**: The skill, the step, and the command that you used.
- **What happened**: The error or the incorrect result. Include only the output lines that show the failure.
- **Workaround or fix**: How you continued after the failure, or the change that you recommend. Quote the line of the skill that you recommend to change.
- **Environment**: The version of the skill (commit SHA or install date), the operating system, and the versions of the applicable tools (`glab --version`, `gh --version`).

Remove all data that is from the project of the user.
This data includes:

- Hostnames and URLs of private instances.
- Repository, group and project names.
- Issue numbers, MR numbers and branch names.
- Usernames and email addresses.
- File paths in the home directory of the user.
- Tokens and passwords.
- Code or text from the repository of the user.

Replace each item with a placeholder of the same type, for example `<gitlab-host>`, `<project>` or `!<mr>`.
Then read the report again. Look only for data from the project of the user.

## 4. Get approval of the text

Show the full title and body to the user.
Ask the user to approve the text before you file it.
File the issue only if the user approves the text.
If the user changes the text, file the text of the user.

## 5. File the issue

Run `gh auth status`.
If `gh` is logged in, file the issue:

```bash
gh issue create -R enjunear/skills --title "<title>" --body-file <report-file>
```

If `gh` is not logged in, give the user a link to file the issue in a browser.
Encode the title and body for a URL:

```
https://github.com/enjunear/skills/issues/new?title=<title>&body=<body>
```

A URL longer than approximately 8000 characters can fail.
If the link is too long, do one of these:

- Make the output in the report shorter.
- Give the user the title and the body as text, and the link https://github.com/enjunear/skills/issues/new. Tell the user to paste the title and the body into the form.

Give the user the URL of the issue, the link, or the text to paste.
