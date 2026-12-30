// Worktree tests use local Git objects only. The origin names are deliberately
// unreachable. No user branch or global Git configuration is changed.
#include "git/GitCommand.h"
#include "git/ReviewTree.h"

#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

namespace {
using namespace heap::git;

bool writeText(const QString& path, const QByteArray& data) {
  QFile file(path);
  return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
}

class ReviewCheckoutTest : public testing::Test {
 protected:
  QTemporaryDir tmp;
  ReviewTree tree;
  QString git;
  QString active;

  ProcOut run(const QStringList& args) const {
    QStringList setup{
        "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgSign=false", "-c", "user.name=Test", "-c", "user.email=test@example.invalid"};
    setup.append(args);
    return runGitCmd(git, tree.repo, setup);
  }

  void SetUp() override {
    git = QStandardPaths::findExecutable("git");
    if(git.isEmpty()) {
      GTEST_SKIP() << "This test needs a local Git executable";
    }
    ASSERT_TRUE(tmp.isValid());
    tree.repo = tmp.filePath(QStringLiteral("Пример checkout"));
    tree.dataDir = tmp.filePath("app");
    tree.address = "company-profile-repo";
    tree.url = "https://forge.example.invalid/team/nested/pay/-/merge_requests/43";
    ASSERT_TRUE(QDir().mkpath(tree.repo));
    ASSERT_TRUE(run({"init", "-q"}).ok);
    ASSERT_TRUE(run({"remote", "add", "origin", "git@forge.example.invalid:team/nested/pay.git"}).ok);
    ASSERT_TRUE(writeText(tree.repo + "/state.txt", "review\n"));
    ASSERT_TRUE(run({"add", "--", "state.txt"}).ok);
    ASSERT_TRUE(run({"commit", "-qm", "reviewed commit"}).ok);
    tree.head = run({"rev-parse", "HEAD"}).out;
    ASSERT_FALSE(tree.head.isEmpty());
    ASSERT_TRUE(run({"checkout", "-qb", "keep-my-work"}).ok);
    ASSERT_TRUE(writeText(tree.repo + "/state.txt", "current\n"));
    ASSERT_TRUE(run({"commit", "-qam", "work on my branch"}).ok);
    active = run({"rev-parse", "HEAD"}).out;
    ASSERT_NE(tree.head, active);
    ASSERT_TRUE(writeText(tree.repo + "/state.txt", "unsaved\n"));
    ASSERT_TRUE(writeText(tree.repo + "/untouched.txt", "untracked\n"));
  }

  void unchanged() const {
    EXPECT_EQ(run({"rev-parse", "HEAD"}).out, active);
    EXPECT_EQ(run({"branch", "--show-current"}).out, "keep-my-work");
    QFile content(tree.repo + "/state.txt");
    ASSERT_TRUE(content.open(QIODevice::ReadOnly));
    EXPECT_EQ(content.readAll(), "unsaved\n");
    EXPECT_TRUE(QFile::exists(tree.repo + "/untouched.txt"));
  }
};

TEST_F(ReviewCheckoutTest, DetachedAtExactCommitAndOnlyItsOwnCleanTreeCanBeRemoved) {
  auto plan = reviewTree(tree, TreeAction::Inspect);
  ASSERT_TRUE(plan.error.isEmpty()) << plan.error.toStdString();
  EXPECT_FALSE(plan.exists);
  EXPECT_FALSE(plan.fetch);
  EXPECT_FALSE(QFile::exists(plan.destination));
  auto created = reviewTree(plan, TreeAction::Create);
  ASSERT_TRUE(created.error.isEmpty()) << created.error.toStdString();
  EXPECT_TRUE(created.exists);
  EXPECT_EQ(run({"-C", created.destination, "rev-parse", "HEAD"}).out, tree.head);
  EXPECT_TRUE(run({"-C", created.destination, "branch", "--show-current"}).out.isEmpty());
  unchanged();

  auto other = tree;
  other.address = "different-account";
  EXPECT_EQ(reviewTree(other, TreeAction::Inspect).error, "review.tree.occupied");
  auto reusable = reviewTree(tree, TreeAction::Inspect);
  ASSERT_TRUE(reusable.error.isEmpty()) << reusable.error.toStdString();
  EXPECT_EQ(reusable.destination, created.destination);
  EXPECT_TRUE(reusable.exists);
  EXPECT_FALSE(reusable.dirty);
  ASSERT_TRUE(writeText(tree.repo + "/.git/info/exclude", "untracked.log\n"));
  const auto ignored = created.destination + "/untracked.log";
  ASSERT_TRUE(writeText(ignored, "local data\n"));
  EXPECT_EQ(reviewTree(reusable, TreeAction::Remove).error, "review.tree.dirty");
  EXPECT_TRUE(QFile::exists(ignored));
  ASSERT_TRUE(QFile::remove(ignored));
  auto removed = reviewTree(reusable, TreeAction::Remove);
  ASSERT_TRUE(removed.error.isEmpty()) << removed.error.toStdString();
  EXPECT_FALSE(QFile::exists(created.destination));
  unchanged();
}

TEST_F(ReviewCheckoutTest, RefusesAnUnrelatedProjectAnExistingFolderAndAChangedRemote) {
  auto other = tree;
  other.url = "https://other.invalid/team/nested/pay/-/merge_requests/43";
  EXPECT_EQ(reviewTree(other, TreeAction::Inspect).error, "review.tree.wrongRepo");
  other.url = "https://forge.example.invalid/another/pay/-/merge_requests/43";
  EXPECT_EQ(reviewTree(other, TreeAction::Inspect).error, "review.tree.wrongRepo");
  auto plan = reviewTree(tree, TreeAction::Inspect);
  ASSERT_TRUE(plan.error.isEmpty()) << plan.error.toStdString();
  ASSERT_TRUE(QDir().mkpath(plan.destination));
  ASSERT_TRUE(writeText(plan.destination + "/user.txt", "stay\n"));
  EXPECT_EQ(reviewTree(plan, TreeAction::Create).error, "review.tree.occupied");
  EXPECT_TRUE(QFile::exists(plan.destination + "/user.txt"));
  other = tree;
  other.parent = tree.repo;
  EXPECT_EQ(reviewTree(other, TreeAction::Inspect).error, "review.tree.nested");
  other = tree;
  other.head = QString(40, 'a');
  auto missing = reviewTree(other, TreeAction::Inspect);
  ASSERT_TRUE(missing.error.isEmpty());
  EXPECT_TRUE(missing.fetch);
  EXPECT_FALSE(QFile::exists(missing.destination));
  ASSERT_TRUE(run({"remote", "set-url", "origin", "git@other.invalid:team/nested/pay.git"}).ok);
  EXPECT_EQ(reviewTree(missing, TreeAction::Create).error, "review.tree.wrongRepo");
  unchanged();
}

TEST_F(ReviewCheckoutTest, PullFromAnHttpsUpstreamMustMatchTheFullGitHubEnterpriseAddress) {
  tree.url = "https://code.example.invalid:8443/org/repo/pull/41";
  ASSERT_TRUE(run({"remote", "add", "upstream", "https://code.example.invalid:8443/org/Repo.git"}).ok);
  const auto plan = reviewTree(tree, TreeAction::Inspect);
  ASSERT_TRUE(plan.error.isEmpty()) << plan.error.toStdString();
  EXPECT_EQ(plan.remote, "upstream");
  EXPECT_TRUE(plan.destination.contains("-pr-41-"));
  auto remote = tree;
  remote.url.replace(":8443", ":8444");
  EXPECT_EQ(reviewTree(remote, TreeAction::Inspect).error, "review.tree.wrongRepo");
  ASSERT_TRUE(run({"remote", "add", "mirror", "https://code.example.invalid:8443/org/repo.git"}).ok);
  EXPECT_EQ(reviewTree(plan, TreeAction::Create).error, "review.tree.ambiguous");
  EXPECT_FALSE(QFile::exists(plan.destination));
  unchanged();
}
}  // namespace
