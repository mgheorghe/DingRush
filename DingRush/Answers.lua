-- DingRush answers to /dr ask, written by Claude (SPEC.md section 6):
--   DingRushAnswers["Name-Realm"] = { {t = epoch, q = "question", a = "answer"}, ... }
-- The navigator shows entries newer than DingRushLog.lastAnswerSeen after a /reload.
DingRushAnswers = DingRushAnswers or {}
