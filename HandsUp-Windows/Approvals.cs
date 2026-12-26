using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace HandsUp;

sealed record QuestionOption(string Label, string? Description);
sealed record Question(string Text, List<QuestionOption> Options, bool MultiSelect);

/// Ce qu'un agent demande. Passe du hook à la fenêtre par un canal nommé, jamais par le disque.
/// `Text` dit tout ce qui serait fait ; `Questions` est rempli quand l'agent pose des questions.
sealed record ApprovalRequest(string SessionId, string Tool, string Text, List<Question>? Questions = null);

/// `Chosen` : pour chaque question, la position des réponses choisies.
sealed record ApprovalDecision(bool Allow, int[][]? Chosen = null);

/// Le hook PermissionRequest de Claude Code. Il transmet la demande à la fenêtre et écrit la réponse.
/// Sans réponse il n'écrit rien : la demande reste dans l'application Claude.
static class ApprovalHook
{
    public const int MaxLength = 64 * 1024;
    const string QuestionTool = "AskUserQuestion";
    static readonly JsonSerializerOptions Relaxed = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static ApprovalRequest? Request(byte[] input)
    {
        if (JsonNode.Parse(input) is not JsonObject root) return null;
        // Un plan demande plus qu'un oui ou un non ; la demande d'un sous-agent peut attendre la fin du hook.
        if (Text(root["session_id"]) is not { } session || Text(root["tool_name"]) is not { } tool || tool == "ExitPlanMode"
            || root.ContainsKey("agent_id") || root["tool_input"] is not JsonObject fields) return null;
        if (tool == QuestionTool) return Questions(fields) is { } questions ? new ApprovalRequest(session, tool, "", questions) : null;
        var text = Describe(fields);
        return text.Length == 0 || Encoding.UTF8.GetByteCount(text) > MaxLength / 2 ? null : new ApprovalRequest(session, Visible(tool), text);
    }

    /// Toutes les questions ou aucune : une réponse partielle paraîtrait complète à l'agent.
    static List<Question>? Questions(JsonObject fields)
    {
        if (fields["questions"] is not JsonArray { Count: > 0 } list) return null;
        var questions = new List<Question>();
        foreach (var item in list)
        {
            if (item is not JsonObject || Text(item["question"]) is not { } text || item["options"] is not JsonArray { Count: > 0 } options) return null;
            var choices = new List<QuestionOption>();
            foreach (var option in options)
            {
                if (option is not JsonObject || Text(option["label"]) is not { } label) return null;
                choices.Add(new QuestionOption(Visible(label), Text(option["description"]) is { } description ? Visible(description) : null));
            }
            questions.Add(new Question(Visible(text), choices, item["multiSelect"] is JsonValue multi && multi.TryGetValue(out bool many) && many));
        }
        return questions;
    }

    /// Tous les champs, pour que rien ne soit accepté sans être vu. La commande ou le fichier d'abord.
    static string Describe(JsonObject fields)
    {
        string[] first = ["command", "file_path"];
        var names = first.Where(fields.ContainsKey).Concat(fields.Select(field => field.Key).Except(first).Order(StringComparer.Ordinal));
        return string.Join("\n", names.Select(name =>
        {
            var text = Visible(Text(fields[name]) ?? fields[name]?.ToJsonString(Relaxed) ?? "null");
            return name == "command" ? text : text.Contains('\n') ? $"{Visible(name)}:\n{text}" : $"{Visible(name)}: {text}";
        }));
    }

    /// Un caractère invisible, ou qui change l'ordre du texte, pourrait déguiser une commande : il
    /// est écrit en toutes lettres.
    public static string Visible(string text)
    {
        var result = new StringBuilder();
        foreach (var rune in text.Replace("\r\n", "\n").EnumerateRunes())
        {
            if (rune.Value == '\n') result.Append('\n');
            else if (rune.Value == '\t') result.Append("    ");
            else if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format or UnicodeCategory.LineSeparator
                     or UnicodeCategory.ParagraphSeparator or UnicodeCategory.PrivateUse or UnicodeCategory.OtherNotAssigned)
                result.Append($"\\u{{{rune.Value:x}}}");
            else result.Append(rune.ToString());
        }
        return result.ToString();
    }

    /// Null quand la décision ne correspond pas à ce qui était demandé.
    public static string? Output(ApprovalDecision decision, byte[] input)
    {
        var root = JsonNode.Parse(input)!.AsObject();
        var isQuestion = Text(root["tool_name"]) == QuestionTool;
        var answer = new JsonObject { ["behavior"] = decision.Allow ? "allow" : "deny" };
        if (!decision.Allow) answer["message"] = "L'utilisateur a refusé cette action dans HandsUp.";
        else if (isQuestion != (decision.Chosen != null)) return null;
        else if (isQuestion)
        {
            // Les réponses repartent dans l'entrée de l'outil, avec ses propres mots.
            var fields = root["tool_input"]!.DeepClone().AsObject();
            var list = fields["questions"]!.AsArray();
            if (list.Count != decision.Chosen!.Length) return null;
            var answers = new JsonObject();
            foreach (var (item, picked) in list.Zip(decision.Chosen))
            {
                var options = item!["options"]!.AsArray();
                if (picked.Length == 0 || picked.Any(index => index < 0 || index >= options.Count)) return null;
                answers[Text(item["question"])!] = string.Join(", ", picked.Select(index => Text(options[index]!["label"])));
            }
            fields["answers"] = answers;
            answer["updatedInput"] = fields;
        }
        return new JsonObject
        {
            ["hookSpecificOutput"] = new JsonObject { ["hookEventName"] = "PermissionRequest", ["decision"] = answer },
        }.ToJsonString(Relaxed);
    }

    /// Ce qu'il faut écrire, après avoir attendu l'utilisateur. `program` est le seul programme dont
    /// la réponse compte : un autre, à l'écoute à sa place, pourrait sinon tout accepter.
    public static string? Answer(byte[] input, string pipeName, string program)
    {
        if (Request(input) is not { } request) return null;
        using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.CurrentUserOnly);
        pipe.Connect(300);
        if (!Native.GetNamedPipeServerProcessId(pipe.SafePipeHandle, out var server)
            || !string.Equals(Native.ProcessPath(server), program, StringComparison.OrdinalIgnoreCase)) return null;
        pipe.Write(Line(request));
        return ReadLine<ApprovalDecision>(pipe).GetAwaiter().GetResult() is { } decision ? Output(decision, input) : null;
    }

    /// Un message par ligne : JSON écrit les retours à la ligne autrement.
    public static byte[] Line<T>(T value) => [.. JsonSerializer.SerializeToUtf8Bytes(value), (byte)'\n'];

    /// Null si l'autre bout ferme avant la fin de la ligne, ou envoie trop.
    public static async Task<T?> ReadLine<T>(Stream stream) where T : class
    {
        var data = new MemoryStream();
        var buffer = new byte[4096];
        while (data.Length <= MaxLength)
        {
            var count = await stream.ReadAsync(buffer);
            if (count == 0) return null;
            var end = Array.IndexOf(buffer, (byte)'\n', 0, count);
            data.Write(buffer, 0, end < 0 ? count : end);
            if (end >= 0) return JsonSerializer.Deserialize<T>(data.ToArray());
        }
        return null;
    }

    static string? Text(JsonNode? node) => node is JsonValue value && value.TryGetValue(out string? text) ? text : null;
}

/// Une demande qui attend une réponse, avec ce que l'utilisateur y a déjà coché.
sealed class PendingApproval(ApprovalRequest request, NamedPipeServerStream? pipe, DateTimeOffset received)
{
    public ApprovalRequest Request => request;
    public NamedPipeServerStream? Pipe => pipe;
    public DateTimeOffset Received => received;
    /// L'agent a été vu en attente depuis l'arrivée de la demande.
    public bool Confirmed;
    public bool Expanded;
    public HashSet<int>[] Chosen { get; } = [.. (request.Questions ?? []).Select(_ => new HashSet<int>())];
}

/// Reçoit les demandes des hooks et leur renvoie les réponses. Tout se passe sur le fil de la fenêtre.
sealed class Approvals(string pipeName)
{
    /// La liste des agents a un instant de retard sur le hook.
    static readonly TimeSpan Grace = TimeSpan.FromSeconds(3);

    public List<PendingApproval> Pending { get; } = [];
    public Action Changed = () => { };

    /// La dernière demande d'un agent : une plus ancienne a pu recevoir sa réponse ailleurs.
    public PendingApproval? Of(Agent agent) => Pending.LastOrDefault(approval => approval.Request.SessionId == agent.SessionId);

    public async Task Listen(CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            NamedPipeServerStream? pipe = null;
            try
            {
                pipe = new NamedPipeServerStream(pipeName, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances,
                                                 PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(stop);
                _ = Serve(pipe);
            }
            catch (OperationCanceledException) { pipe?.Dispose(); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                pipe?.Dispose();
                await Task.Delay(5000);
            }
        }
    }

    async Task Serve(NamedPipeServerStream pipe)
    {
        PendingApproval? approval = null;
        try
        {
            if (await ApprovalHook.ReadLine<ApprovalRequest>(pipe) is not { } request) return;
            approval = new PendingApproval(request, pipe, DateTimeOffset.Now);
            Pending.Add(approval);
            Changed();
            // Se termine quand le hook s'en va, avec ou sans réponse.
            _ = await pipe.ReadAsync(new byte[1]);
        }
        catch (Exception error) when (error is IOException or ObjectDisposedException or OperationCanceledException or JsonException) { }
        finally
        {
            pipe.Dispose();
            if (approval != null && Pending.Remove(approval)) Changed();
        }
    }

    public async void Answer(PendingApproval approval, ApprovalDecision decision)
    {
        if (!Pending.Remove(approval)) return;
        Changed();
        try { if (approval.Pipe != null) await approval.Pipe.WriteAsync(ApprovalHook.Line(decision)); }
        catch (Exception error) when (error is IOException or ObjectDisposedException or InvalidOperationException) { }
    }

    /// Oublie ce qui a reçu sa réponse ailleurs : l'agent n'attend plus. Le hook est libéré, il
    /// n'attend jamais des boutons qui ne sont plus affichés.
    public bool Update(List<Agent> agents, DateTimeOffset now)
    {
        var waiting = agents.Where(agent => agent.NeedsYou).Select(agent => agent.SessionId).ToHashSet();
        foreach (var approval in Pending.Where(approval => waiting.Contains(approval.Request.SessionId))) approval.Confirmed = true;
        var dropped = Pending.Where(approval => !waiting.Contains(approval.Request.SessionId)
                                                && (approval.Confirmed || now - approval.Received > Grace)).ToList();
        foreach (var approval in dropped)
        {
            Pending.Remove(approval);
            approval.Pipe?.Dispose();
        }
        return dropped.Count > 0;
    }
}
