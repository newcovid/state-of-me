using System.Text;

namespace StateOfMe.Worker;

public static class Program
{
    public static async Task<int> Main(string[] args)
    {
        Console.InputEncoding = Encoding.UTF8;
        Console.OutputEncoding = new UTF8Encoding(false);

        for (int i = 0; i < args.Length - 1; i++)
        {
            if (args[i] == "--settings-dir" && !string.IsNullOrWhiteSpace(args[i + 1]))
            {
                Environment.SetEnvironmentVariable("SOM_STATE_DIR", args[i + 1]);
                break;
            }
        }

        var stdoutLock = new object();
        void WriteLine(string json)
        {
            lock (stdoutLock)
            {
                Console.Out.WriteLine(json);
                Console.Out.Flush();
            }
        }

        using var server = new WorkerServer(notifySender: WriteLine);

        while (!server.ShutdownRequested)
        {
            string? line;
            try
            {
                line = await Console.In.ReadLineAsync();
            }
            catch
            {
                break;
            }

            if (line == null)
                break;
            if (string.IsNullOrWhiteSpace(line))
                continue;

            var response = await server.HandleLineAsync(line);
            WriteLine(response);
        }

        return 0;
    }
}
