namespace HandsUp;

/// Ce qui vient de se passer, calculé en comparant deux listes d'agents, sans fenêtre ni horloge.
/// Chaque nouvelle part de la précédente : relire la même liste ne donne donc plus rien de nouveau.
/// `Batch` : ceux qui ont terminé depuis la dernière fois que tout était calme.
sealed record News(List<Agent> Agents, HashSet<string> Batch, List<Agent> Finished, List<Agent> Waiting, List<Agent> Replied, bool AllDone)
{
    /// De quoi ramener la fenêtre. « A répondu » compte, mais n'est pas « a terminé ».
    public bool Any => Finished.Count > 0 || Waiting.Count > 0 || Replied.Count > 0;

    public static News After(News? before, List<Agent> agents)
    {
        // Ce qui était déjà là au lancement n'est pas une nouvelle.
        if (before == null) return new News(agents, [], [], [], [], false);
        // La date fait partie de la clé : une deuxième question du même agent est une nouvelle.
        List<Agent> New(Func<Agent, bool> match)
        {
            var known = before.Agents.Where(match).Select(agent => (agent.Key, agent.Since)).ToHashSet();
            return [.. agents.Where(agent => match(agent) && !known.Contains((agent.Key, agent.Since)))];
        }
        var done = New(agent => agent.State == AgentStatus.Done);
        var finished = done.Where(agent => agent.IsFinished).ToList();
        // Un agent absent de la liste précédente a fini plus tôt, en sommeil ou pendant une pause : pas de fête pour lui.
        var batch = agents.Where(agent => before.Batch.Contains(agent.Key) || (finished.Contains(agent) && before.Agents.Any(old => old.Key == agent.Key))).Select(agent => agent.Key).ToHashSet();
        var calm = agents.All(agent => agent.IsFinished || agent.State == AgentStatus.Idle);
        // Au moins deux dans la même vague : sinon la fête partirait à chaque réponse d'un agent seul.
        return new News(agents, calm ? [] : batch, finished, New(agent => agent.NeedsYou), [.. done.Except(finished)],
                        calm && finished.Any(agent => batch.Contains(agent.Key)) && batch.Count >= 2);
    }

    /// Pendant une pause : rien n'est annoncé, et ce qui arrive est laissé de côté pour redevenir une
    /// nouvelle à la fin.
    public static News Held(News? before, List<Agent> agents)
    {
        var news = After(before, agents);
        return new News([.. agents.Except(news.Finished).Except(news.Waiting).Except(news.Replied)], [], [], [], [], false);
    }
}

/// Dit quand l'utilisateur revient : cinq minutes sans clavier ni souris, ou une session verrouillée.
/// Seul un changement du compteur de Windows compte, jamais sa valeur : il repart de zéro tous les
/// 49 jours. Le temps passé en veille est compté, puisque l'heure continue d'avancer.
sealed class Absence
{
    static readonly TimeSpan Limit = TimeSpan.FromMinutes(5);
    uint input;
    DateTimeOffset? seen;
    bool wasLocked;

    /// Le début de l'absence, une seule fois, au premier geste du retour.
    public DateTimeOffset? Ended(uint lastInput, bool locked, DateTimeOffset now)
    {
        if (seen != null && locked) { wasLocked = true; return null; }
        if (seen != null && lastInput == input && !wasLocked) return null;
        var left = wasLocked || now - seen >= Limit ? seen : null;
        (input, seen, wasLocked) = (lastInput, now, false);
        return left;
    }
}

/// Ce qui s'est passé pendant une absence. Ceux qui attendent sont gardés un par un, pour ne plus
/// compter ceux qui ont eu leur réponse.
sealed record Recap(int Finished, List<Agent> Waiting)
{
    /// Null si rien n'est arrivé pendant l'absence.
    public static Recap? Of(List<Agent> agents, DateTimeOffset left)
    {
        bool Since(Agent agent) => agent.Since > left.ToUnixTimeSeconds();
        var recap = new Recap(agents.Count(agent => agent.IsFinished && Since(agent)), [.. agents.Where(agent => agent.NeedsYou)]);
        return recap.Finished > 0 || recap.Waiting.Any(Since) ? recap : null;
    }

    /// Null quand il n'y a plus rien à dire.
    public string? Text(List<Agent> agents)
    {
        var waiting = Waiting.Count(old => agents.Any(agent => agent.NeedsYou && agent.Key == old.Key && agent.Since == old.Since));
        var parts = new[]
        {
            Finished > 1 ? $"{Finished} ont terminé" : Finished == 1 ? "1 a terminé" : "",
            waiting > 1 ? $"{waiting} vous attendent" : waiting == 1 ? "1 vous attend" : "",
        }.Where(part => part.Length > 0).ToList();
        return parts.Count == 0 ? null : string.Join(", ", parts);
    }
}
