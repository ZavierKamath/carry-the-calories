class Draft:
    """One dictation session. Each revision represents a new transcript snapshot."""

    def __init__(self):
        self.revision = -1
        self.pending = []
        self.stable = []
        self.finished = False

    def receive(self, revision, rows, final=False):
        if self.finished or revision <= self.revision:
            return
        self.revision = revision
        self.finished = final
        # Never append deltas: the speaker can retract or revise any earlier food.
        count = 0
        for old, new in zip(self.pending, rows):
            if old != new:
                break
            count += 1
        self.stable = rows if final else rows[:count]
        self.pending = rows
