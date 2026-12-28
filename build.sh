#!/bin/zsh
set -eu
cd "${0:A:h}"
sources=(Flow.swift Group.swift Story.swift Workflow.swift Diagram.swift Login.swift Ticket.swift NewFeature.swift Review.swift QuestionHelp.swift Design.swift ProjectSource.swift Export.swift Stages.swift Orch.swift Agents.swift AgentAPI.swift ClaudeSession.swift AgentCommand.swift Command.swift Panes.swift AgentBoard.swift Worktree.swift Pipeline.swift StoryView.swift GroupView.swift Meter.swift Automation.swift DesignFlow.swift Repository.swift Notify.swift Markdown.swift Obsidian.swift DesignSource.swift ReviewStage.swift StageTime.swift GroupRun.swift Shelf.swift)
swiftc -j 4 "${sources[@]}" "$@"
